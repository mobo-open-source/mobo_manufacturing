import 'package:shared_preferences/shared_preferences.dart';

import '../../../../Scrap/service/scrap_move_service.dart';
import '../../../../core/company/session/company_session_manager.dart';
import '../../../../WorkOrders/service/running_since.dart';
import '../../../../WorkOrders/service/work_order_state_labels.dart';
import '../../../../shared/models/scrap_result.dart';
import '../../../../shared/utils/odoo_error.dart';
import '../../../../shared/utils/odoo_fields.dart';
import '../../MoList/model/bom_model.dart';
import '../models/bom.dart';
import '../models/lost_reason.dart';
import '../models/mo_lot_info.dart';
import '../models/mo_work_order.dart';
import '../models/product.dart';
import '../models/stock_move.dart';
import '../models/unbuild_outcome.dart';
import '../models/user_model.dart';
import '../models/work_center.dart';
import 'mo_production_service.dart';

/// Service layer responsible for all Odoo RPC calls related to Manufacturing Orders (MRP).
///
/// This class handles:
/// • Loading MO, work orders, components (stock moves), BOMs, products, users, work centers
/// • Creating/updating/deleting stock moves and work orders
/// • Starting/pausing/finishing work orders
/// • Confirming/cancelling/marking done/scrap/unbuild operations
/// • Blocking/unblocking work centers during production
///
/// All methods use `CompanySessionManager.callKwWithCompany` for authenticated Odoo RPC calls.
/// Most methods return empty lists or `false` on any exception (silent failure pattern).
class MoFormService {
  int? userId;
  int? companyId;
  String url = '';

  final OdooCall _call;
  final Future<int> Function() _serverMajor;
  final Future<bool> Function(String model, String field) _hasField;

  MoFormService({
    OdooCall? call,
    Future<int> Function()? serverMajor,
    Future<bool> Function(String model, String field)? hasField,
  }) : _call =
           call ??
           ((payload) => CompanySessionManager.callKwWithCompany(payload)),
       _serverMajor = serverMajor ?? MoProductionService.sessionMajor,
       _hasField = hasField ?? OdooFields.has;

  /// Odoo 20 removed `stock.scrap`; a scrap is a flagged `stock.move` there.
  Future<bool> get _scrapIsMove => ScrapMoveService.isAvailable(_hasField);

  /// Initializes session context (currently just checks for active session).
  ///
  /// Throws exception if no session is active.
  Future<void> initializeClient() async {
    final session = await CompanySessionManager.getCurrentSession();
    if (session == null) throw Exception("No active session");
    // The names this server gives the work order states, for the badges of the
    // Operations tab ("To Do", not "Ready", on Odoo 19/20). Once per account.
    await WorkOrderStateLabels.ensureLoaded(_call);
  }

  /// Loads all raw material stock moves (components) for a given manufacturing order.
  Future<List<StockMove>> loadProductMoves(int moId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      // Only the ids: every other field of the order is read by [loadMo]
      // already, and reading them all again (computed ones included) was a
      // large part of the time the form took to open.
      final mrp = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.production',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', moId],
          ],
        ],
        'kwargs': {
          'fields': ['move_raw_ids'],
        },
      });

      if (mrp != null && mrp is List && mrp.isNotEmpty) {
        final mrpRecord = mrp.first as Map<String, dynamic>;

        final moveItems =
            await CompanySessionManager.callKwWithCompany({
                  'model': 'stock.move',
                  'method': 'search_read',
                  'args': [
                    [
                      ['id', 'in', mrpRecord['move_raw_ids']],
                    ],
                  ],
                  'kwargs': {},
                })
                as List<dynamic>?;

        if (moveItems != null) {
          return moveItems.map((item) => StockMove.fromJson(item)).toList();
        }
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Loads BOM lines (components) for a specific Bill of Materials.
  Future<List<StockMove>> loadBomLine(int bomId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      final result = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.bom.line',
        'method': 'search_read',
        'args': [
          [
            ['bom_id', '=', bomId],
          ],
        ],
        'kwargs': {
          'fields': ['product_id', 'product_qty'],
        },
      });

      if (result == null) return [];

      return (result as List).map((e) => StockMove.fromJson(e)).toList();
    } catch (e) {
      return [];
    }
  }

  /// Loads all work orders linked to a manufacturing order.
  ///
  /// Each row says whether the signed-in user is running it and since when,
  /// so timers can follow work orders started outside the app.
  Future<List<MoWorkOrder>> loadWorkOrders(int moId) async {
    // Taken before the first request: a timer pressed on this device after this
    // moment is newer than what these rows will say.
    final requestedAt = DateTime.now();
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final mrp = await _call({
        'model': 'mrp.production',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', moId],
          ],
        ],
        // Only the ids, as in [loadProductMoves].
        'kwargs': {
          'fields': ['workorder_ids'],
        },
      });

      if (mrp != null && mrp is List && mrp.isNotEmpty) {
        final mrpRecord = mrp.first as Map<String, dynamic>;

        final moveItems =
            await _call({
                  'model': 'mrp.workorder',
                  'method': 'search_read',
                  'args': [
                    [
                      ['id', 'in', mrpRecord['workorder_ids']],
                    ],
                  ],
                  'kwargs': {},
                })
                as List<dynamic>?;

        if (moveItems != null) {
          final workOrders = moveItems
              .map((item) => MoWorkOrder.fromJson(item))
              .toList();
          final since = await fetchRunningSince(_call, [
            for (final workOrder in workOrders)
              if (workOrder.isUserWorking) workOrder.id,
          ]);
          final stateHasBlocked = await _serverMajor() >= 19;
          return [
            for (final workOrder in workOrders)
              workOrder.withServerState(
                workingSince: since[workOrder.id],
                requestedAt: requestedAt,
                stateHasBlocked: stateHasBlocked,
              ),
          ];
        }
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Loads basic data of a single manufacturing order by ID.
  Future<List<dynamic>> loadMo(int moId) async {
    try {
      final moItems =
          await CompanySessionManager.callKwWithCompany({
                'model': 'mrp.production',
                'method': 'search_read',
                'args': [
                  [
                    ['id', '=', moId],
                  ],
                ],
                'kwargs': {'fields': []},
              })
              as List<dynamic>?;

      return moItems ?? [];
    } catch (e) {
      return [];
    }
  }

  /// A cheap fingerprint of what the form shows of order [moId]: when the
  /// order and its component lines were last written. Anything done to them
  /// elsewhere — in Odoo's backend, on another device — changes it, so the
  /// form only has to re-read everything when this differs. Null when it
  /// cannot be read.
  Future<String?> loadMoStamp(int moId) async {
    try {
      final mo = await _call({
        'model': 'mrp.production',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', moId],
          ],
        ],
        'kwargs': {
          'fields': ['write_date'],
        },
      });
      final moves = await _call({
        'model': 'stock.move',
        'method': 'search_read',
        'args': [
          [
            '|',
            ['raw_material_production_id', '=', moId],
            ['production_id', '=', moId],
          ],
        ],
        'kwargs': {
          'fields': ['write_date'],
        },
      });
      if (mo is! List || mo.isEmpty) return null;
      final moveDates = <String>[
        if (moves is List)
          for (final move in moves.whereType<Map>())
            '${move['id']}@${move['write_date']}',
      ]..sort();
      return '${(mo.first as Map)['write_date']}|${moveDates.join(',')}';
    } catch (_) {
      return null;
    }
  }

  /// The priority star (`priority`: `'1'` starred, `'0'` normal).
  Future<void> setPriority(int moId, bool starred) => _call({
    'model': 'mrp.production',
    'method': 'write',
    'args': [
      [moId],
      {'priority': starred ? '1' : '0'},
    ],
    'kwargs': {},
  });

  /// The orders one of the form's links opens — Child MO, Source MO,
  /// Backorders — found by pressing that link's button on the server
  /// ([method], e.g. `action_view_mrp_production_sources`) and reading the
  /// orders its action points at. Odoo works out which orders they are
  /// (through the procurement groups, which differ between versions), so the
  /// app lists exactly the ones Odoo's button opens.
  Future<List<Map<String, dynamic>>> loadRelatedOrders(
    int moId,
    String method,
  ) async {
    final action = await _call({
      'model': 'mrp.production',
      'method': method,
      'args': [
        [moId],
      ],
      'kwargs': {},
    });
    final domain = relatedOrdersDomain(action);
    if (domain == null) return const [];
    return loadOrders(domain);
  }

  /// The orders matching [domain], with what a list of them and the order
  /// form need, in Odoo's list order.
  Future<List<Map<String, dynamic>>> loadOrders(List<dynamic> domain) async {
    final rows = await _call({
      'model': 'mrp.production',
      'method': 'search_read',
      'args': [domain],
      'kwargs': {
        'fields': [
          'name',
          'state',
          'product_id',
          'product_tmpl_id',
          'product_qty',
          'qty_produced',
          'date_start',
          'priority',
          // The unit is `product_uom_id` up to 19 and `uom_id` from 20.
          if (await _hasField('mrp.production', 'uom_id'))
            'uom_id'
          else
            'product_uom_id',
        ],
        'order': 'priority desc, date_start asc, id',
      },
    });
    if (rows is! List) return const [];
    return [
      for (final row in rows.whereType<Map>()) Map<String, dynamic>.from(row),
    ];
  }

  /// The domain of the orders an `ir.actions.act_window` on `mrp.production`
  /// shows: its `res_id` for one order, else its `domain`. Null when the
  /// action is not one.
  static List<dynamic>? relatedOrdersDomain(dynamic action) {
    if (action is! Map) return null;
    final resId = action['res_id'];
    if (resId is int && resId > 0) {
      return [
        ['id', '=', resId],
      ];
    }
    final domain = action['domain'];
    if (domain is List) return domain;
    return null;
  }

  /// Loads detailed data of a single product by ID.
  Future<List<dynamic>> loadProductDetails(int id) async {
    final prefs = await SharedPreferences.getInstance();
    userId = prefs.getInt('userId') ?? 0;

    final productItems = await CompanySessionManager.callKwWithCompany({
      'model': 'product.product',
      'method': 'search_read',
      'args': [
        [
          ['id', '=', id],
        ],
      ],
      'kwargs': {},
    });

    return productItems ?? [];
  }

  /// The cost price (`standard_price`) of each of [ids], in one request:
  /// product id → unit cost.
  ///
  /// For the MO overview and its PDF, which need nothing but the cost.
  /// [loadProductDetails] reads the whole record — every field, the base64
  /// product images included — and one product at a time, which is what kept
  /// the overview on its placeholders for so long.
  ///
  /// Archived products are read too (a component can be archived after the
  /// order was made). A product the server did not return has no entry; read
  /// it as `0.0`, as an unset cost is.
  Future<Map<int, double>> loadUnitCosts(Iterable<int?> ids) async {
    final wanted = <int>{
      for (final id in ids)
        if (id != null) id,
    };
    if (wanted.isEmpty) return {};

    final rows = await _call({
      'model': 'product.product',
      'method': 'search_read',
      'args': [
        [
          ['id', 'in', wanted.toList()],
        ],
      ],
      'kwargs': {
        'fields': ['standard_price'],
        'context': {'active_test': false},
      },
    });

    return {
      if (rows is List)
        for (final row in rows)
          if (row is Map && row['id'] is int)
            row['id'] as int:
                (row['standard_price'] as num?)?.toDouble() ?? 0.0,
    };
  }

  /// Loads all available products (limited fields: id, name, list_price).
  Future<List<Product>> loadProducts() async {
    try {
      final result = await CompanySessionManager.callKwWithCompany({
        'model': 'product.product',
        'method': 'search_read',
        'args': [[]],
        'kwargs': {
          // `tracking` tells the component lines which products are consumed by
          // lot/serial (their quantity is never typed in).
          // `display_name` is the label Odoo shows: reference and variant.
          'fields': ['id', 'name', 'display_name', 'list_price', 'tracking'],
        },
      });

      if (result is List) {
        return result.map((item) => Product.fromJson(item)).toList();
      } else {
        return [];
      }
    } catch (e) {
      return [];
    }
  }

  /// Loads all Bills of Materials (no domain filter — full list).
  Future<List<Bom>> loadBom() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final bomDetails =
          await CompanySessionManager.callKwWithCompany({
                'model': 'mrp.bom',
                'method': 'search_read',
                'args': [[]],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (bomDetails != null) {
        return bomDetails.map((item) => Bom.fromJson(item)).toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Gets the product template ID from a product variant ID.
  Future<int?> loadProductTemplateId(int productId) async {
    try {
      final result =
          await CompanySessionManager.callKwWithCompany({
                'model': 'product.product',
                'method': 'search_read',
                'args': [
                  [
                    ['id', '=', productId],
                  ],
                ],
                'kwargs': {
                  'fields': ['product_tmpl_id'],
                },
              })
              as List<dynamic>?;

      if (result != null && result.isNotEmpty) {
        final tmpl = result[0]['product_tmpl_id'];
        if (tmpl is List && tmpl.isNotEmpty) {
          return tmpl[0] as int;
        }
      }

      return null;
    } catch (e) {
      return null;
    }
  }

  /// The bills of materials a new manufacturing order of [productId] (a
  /// variant) may use, the one Odoo fills in first.
  ///
  /// The `bom_id` domain of `mrp.production` on Odoo 17 to 20: a *Manufacture*
  /// BoM of this very variant, or of its template with no variant set, in the
  /// order's company or in none — ordered as `mrp.bom._bom_find` orders them
  /// (`sequence, product_id, id`), so the first is the one Odoo picks.
  ///
  /// Going through the variant rather than looking its template up first means
  /// a variant created after the app last cached its products still finds its
  /// BoM.
  Future<List<Bom>> loadBomsForProduct(int productId, {int? companyId}) async {
    final result = await CompanySessionManager.callKwWithCompany({
      'model': 'mrp.bom',
      'method': 'search_read',
      'args': [bomDomainForProduct(productId, companyId: companyId)],
      'kwargs': {
        'fields': ['id', 'display_name', 'product_tmpl_id', 'product_id'],
        'order': 'sequence, product_id, id',
      },
    });
    if (result is! List) return [];
    return [
      for (final row in result)
        if (row is Map<String, dynamic>) Bom.fromJson(row),
    ];
  }

  /// The domain of [loadBomsForProduct].
  static List<dynamic> bomDomainForProduct(int productId, {int? companyId}) => [
    ['type', '=', 'normal'],
    '|',
    ['product_id', '=', productId],
    '&',
    ['product_id', '=', false],
    ['product_tmpl_id.product_variant_ids', '=', productId],
    if (companyId != null)
      [
        'company_id',
        'in',
        [false, companyId],
      ],
  ];

  /// Loads all BOMs for a given product template ID.
  Future<List<Bom>> loadBomId(id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final bomDetails =
          await CompanySessionManager.callKwWithCompany({
                'model': 'mrp.bom',
                'method': 'search_read',
                'args': [
                  [
                    ['product_tmpl_id', '=', id],
                  ],
                ],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (bomDetails != null) {
        return bomDetails.map((item) => Bom.fromJson(item)).toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Loads all users (limited fields: id, name, login, email).
  Future<List<UserModel>> loadUsers() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      final userDetails = await CompanySessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'search_read',
        'args': [[]],
        'kwargs': {
          'fields': ['id', 'name', 'login', 'email'],
        },
      });

      if (userDetails is List) {
        return userDetails.map((item) => UserModel.fromJson(item)).toList();
      } else {
        return [];
      }
    } catch (e) {
      return [];
    }
  }

  /// Loads all work centers.
  Future<List<WorkCenter>> loadWorkCenters() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final workCenterDetails =
          await CompanySessionManager.callKwWithCompany({
                'model': 'mrp.workcenter',
                'method': 'search_read',
                'args': [[]],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (workCenterDetails != null) {
        return workCenterDetails
            .map((item) => WorkCenter.fromJson(item))
            .toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Loads products that can be scrapped for this MO.
  ///
  /// Logic differs:
  /// - If MO is 'done' → only the produced product
  /// - Otherwise → all raw materials from stock moves
  Future<List<Product>> loadProductScrap(
    moItem,
    List<StockMove> moveProducts,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      List<dynamic> productItems;
      List<dynamic> productIds = [];

      // `tracking` decides whether the scrap dialog must ask for a lot/serial.
      const scrapProductFields = ['id', 'name', 'tracking'];

      if (moItem[0]['state'] == 'done') {
        productItems =
            await CompanySessionManager.callKwWithCompany({
                  'model': 'product.product',
                  'method': 'search_read',
                  'args': [
                    [
                      ['id', '=', moItem[0]['product_id'][0]],
                    ],
                  ],
                  'kwargs': {'fields': scrapProductFields},
                })
                as List<dynamic>? ??
            [];
      } else {
        for (var stockMove in moveProducts) {
          if (stockMove.productId != null && stockMove.productId!.isNotEmpty) {
            productIds.add(stockMove.productId![0]);
          }
        }

        productItems =
            await CompanySessionManager.callKwWithCompany({
                  'model': 'product.product',
                  'method': 'search_read',
                  'args': [
                    [
                      ['id', 'in', productIds],
                    ],
                  ],
                  'kwargs': {'fields': scrapProductFields},
                })
                as List<dynamic>? ??
            [];
      }

      return productItems.map((item) => Product.fromJson(item)).toList();
    } catch (e) {
      return [];
    }
  }

  /// Loads stock move lines for a specific stock move (detailed consumption tracking).
  Future<List<dynamic>> loadProductsMoveLine(int id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      final productItems =
          await CompanySessionManager.callKwWithCompany({
                'model': 'stock.move.line',
                'method': 'search_read',
                'args': [
                  [
                    ['move_id', '=', id],
                  ],
                ],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (productItems != null) {
        return productItems;
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  /// Loads all scrap records linked to this manufacturing order.
  ///
  /// On Odoo 20 these are `stock.move` records (`is_scrap`), handed back in the
  /// `stock.scrap` shape [ScrapPage] reads.
  Future<List<dynamic>> loadStockScrap(int id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      if (await _scrapIsMove) {
        return await ScrapMoveService(
          _call,
        ).search(ScrapMoveService.productionDomain(id));
      }

      final scrapItems =
          await _call({
                'model': 'stock.scrap',
                'method': 'search_read',
                'args': [
                  [
                    ['production_id', '=', id],
                  ],
                ],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (scrapItems != null) {
        return scrapItems;
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  /// Loads all unbuild records linked to this manufacturing order.
  Future<List<dynamic>> loadUnbuildOrders(int id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      final unbuildItems =
          await _call({
                'model': 'mrp.unbuild',
                'method': 'search_read',
                'args': [
                  [
                    ['mo_id', '=', id],
                  ],
                ],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (unbuildItems != null) {
        return await _withUnbuildLot(unbuildItems);
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  /// Gives Odoo 20's unbuild records the `lot_id` pair [UnbuildPage] reads.
  ///
  /// 20 replaced the single `mrp.unbuild.lot_id` with the many2many `lot_ids`,
  /// which only carries ids, so the names are fetched here.
  Future<List<dynamic>> _withUnbuildLot(List<dynamic> unbuilds) async {
    // Only 20 has `lot_ids`; earlier servers already send the `lot_id` pair.
    if (!await _hasField('mrp.unbuild', 'lot_ids')) return unbuilds;

    final ids = <int>{
      for (final unbuild in unbuilds.whereType<Map>())
        if (unbuild['lot_ids'] is List)
          ...(unbuild['lot_ids'] as List).whereType<int>(),
    };
    final names = await loadLotNames(ids);

    return [
      for (final unbuild in unbuilds)
        if (unbuild is Map)
          {...unbuild, 'lot_id': _lotPair(unbuild['lot_ids'], names)}
        else
          unbuild,
    ];
  }

  /// `[firstId, 'name, name…']` for a many2many of lots, `false` when empty —
  /// the shape of the many2one these screens used to get.
  static dynamic _lotPair(dynamic lotIds, Map<int, String> names) {
    final ids = lotIds is List ? lotIds.whereType<int>().toList() : <int>[];
    if (ids.isEmpty) return false;
    return [ids.first, ids.map((id) => names[id] ?? '').join(', ')];
  }

  /// Names of the lots/serials [ids] (`stock.lot`), empty when they cannot be
  /// read — callers then just show no name.
  Future<Map<int, String>> loadLotNames(Iterable<int> ids) async {
    final unique = ids.toSet().toList();
    if (unique.isEmpty) return const {};
    try {
      final rows = await _call({
        // `stock.production.lot` was renamed `stock.lot` in Odoo 17.
        'model': await _serverMajor() >= 17
            ? 'stock.lot'
            : 'stock.production.lot',
        'method': 'read',
        'args': [
          unique,
          ['name'],
        ],
        'kwargs': {},
      });
      if (rows is! List) return const {};
      return {
        for (final row in rows.whereType<Map>())
          if (row['id'] is int)
            row['id'] as int: (row['name'] ?? '').toString(),
      };
    } catch (_) {
      return const {};
    }
  }

  /// Name of the lot/serial a finished order produced, `'-'` when none.
  ///
  /// `lot_producing_id` (many2one, already carries the name) up to Odoo 18,
  /// `lot_producing_ids` (many2many, ids only) from 19.
  Future<String> producedLotLabel(Map<dynamic, dynamic> mo) async {
    final single = mo['lot_producing_id'];
    if (single is List && single.length > 1) return single[1].toString();

    final many = mo['lot_producing_ids'];
    if (many is! List) return '-';
    final ids = many.whereType<int>().toList();
    if (ids.isEmpty) return '-';
    final names = await loadLotNames(ids);
    final label = ids
        .map((id) => names[id] ?? '')
        .where((name) => name.isNotEmpty)
        .join(', ');
    return label.isEmpty ? '-' : label;
  }

  /// Loads all available work center productivity loss reasons (used for blocking).
  ///
  /// Filtered to `manual = True`, exactly like Odoo's own "Block Workcenter"
  /// wizard (`loss_id` field domain in `mrp_workcenter_block_view.xml`) —
  /// reasons such as "Fully Productive Time" or "Reduced Speed" are recorded
  /// automatically and were never meant to be picked by hand.
  Future<List<LostReason>> loadLostReason() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final lostReasonItems =
          await CompanySessionManager.callKwWithCompany({
                'model': 'mrp.workcenter.productivity.loss',
                'method': 'search_read',
                'args': [
                  [
                    ['manual', '=', true],
                  ],
                ],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (lostReasonItems != null) {
        return lostReasonItems
            .map((item) => LostReason.fromJson(item))
            .toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// **Deprecated / unsafe** — attempts to add a new component line by writing to `move_raw_ids`.
  ///
  /// Note: This method is likely incorrect — writing command [0,0,{...}] should usually be done via
  /// `create` on `stock.move` or proper onchange/compute logic on mrp.production.
  Future<int?> addProductToLine(
    int moId,
    int productId,
    String productName,
    double toConsume,
    double? quantity,
    int moProductId,
  ) async {
    try {
      final result = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.production',
        'method': 'write',
        'args': [
          moId,
          {
            'product_id': moProductId,
            'move_raw_ids': [
              [
                0,
                0,
                {
                  'product_id': productId,
                  'product_uom_qty': toConsume,
                  // Left out for a lot/serial-tracked component: its quantity
                  // is the sum of its lot lines, and a typed one would create
                  // a line without a lot.
                  if (quantity != null) 'quantity': quantity,
                },
              ],
            ],
          },
        ],
        'kwargs': {},
      });

      return result;
    } catch (e) {
      return null;
    }
  }

  /// Updates fields on an existing stock move (product, quantity, to-consume qty).
  ///
  /// Odoo 19 removed `name` from `stock.move` (`_rec_name` is now `reference`,
  /// and the description comes from the product via `description_picking`).
  /// Sending it there makes the server reject the *entire* write with
  /// `ValueError: Invalid field 'name' in 'stock.move'`, so the product and
  /// quantity changes are lost along with it — hence the probe.
  ///
  /// Throws on RPC/server failure so the caller can surface the real message
  /// instead of the edit appearing to succeed and silently reverting.
  Future<bool> updateProductMove(
    int moveId,
    int productId,
    String productName,
    double? quantity,
    double toConsume,
  ) async {
    final values = <String, dynamic>{
      'product_id': productId,
      // `null` = a lot/serial-tracked component: Odoo derives its quantity from
      // the lot lines, and writing one here makes a line with no lot (*You need
      // to supply a Lot/Serial Number…* when the order is finished).
      if (quantity != null) 'quantity': quantity,
      'product_uom_qty': toConsume,
    };
    if (await OdooFields.has('stock.move', 'name')) {
      values['name'] = productName;
    }

    final response = await CompanySessionManager.callKwWithCompany({
      'model': 'stock.move',
      'method': 'write',
      'args': [
        [moveId],
        values,
      ],
      'kwargs': {},
    });
    return response != null;
  }

  /// Updates the `picked` flag on a stock move (used during manual consumption).
  Future<bool> updateConsume(int moveId, bool consume) async {
    try {
      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'stock.move',
        'method': 'write',
        'args': [
          [moveId],
          {'picked': consume},
        ],
        'kwargs': {},
      });
      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Deletes a stock move (component line) from the manufacturing order.
  Future<bool> deleteProductMove(int moveId) async {
    try {
      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'stock.move',
        'method': 'unlink',
        'args': [
          [moveId],
        ],
        'kwargs': {},
      });
      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Starts a work order (calls `button_start` on `mrp.workorder`).
  Future<dynamic> startWorkOrder(int moId, int workOrderId) async {
    try {
      await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.workorder',
        'method': 'button_start',
        'args': [
          [workOrderId],
        ],
        'kwargs': {},
      });

      return true;
    } catch (e) {
      return false;
    }
  }

  /// Finishes / marks a work order as done (`button_finish`).
  Future<dynamic> stopWorkOrder(int moId, int workOrderId) async {
    try {
      await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.workorder',
        'method': 'button_finish',
        'args': [
          [workOrderId],
        ],
        'kwargs': {},
      });
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Sets a work order to pending / paused state (`button_pending`).
  Future<dynamic> pauseWorkOrder(int moId, int workOrderId) async {
    try {
      await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.workorder',
        'method': 'button_pending',
        'args': [
          [workOrderId],
        ],
        'kwargs': {},
      });
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Blocks production at a work center (creates productivity loss record + calls `button_block`).
  ///
  /// The loss line carries only the work center, as Odoo's own *Block* wizard
  /// (`act_mrp_block_workcenter`) creates it. With a `workorder_id` on it,
  /// `button_block` — `workcenter_id.order_ids.end_all()` — closes the very line
  /// just created, the work center never ends up blocked and the later
  /// `button_unblock` fails with *It has already been unblocked*. The four
  /// versions' `button_block`, `end_all` and `unblock` are identical.
  Future<bool> blockWorkOrder(
    int moId,
    int workOrderId,
    int workCenterId,
    selectedReason,
    String description,
  ) async {
    try {
      final response = await _call({
        'model': 'mrp.workcenter.productivity',
        'method': 'create',
        'args': [
          {
            'loss_id': selectedReason,
            'description': description,
            'workcenter_id': workCenterId,
          },
        ],
        'kwargs': {},
      });

      await _call({
        'model': 'mrp.workcenter.productivity',
        'method': 'button_block',
        'args': [
          [response],
        ],
        'kwargs': {},
      });

      return true;
    } catch (e) {
      return false;
    }
  }

  /// Unblocks a work order (`button_unblock` on `mrp.workorder`).
  Future<dynamic> unblockWorkOrder(
    int moId,
    int workOrderId,
    int workCenterId,
  ) async {
    try {
      // A work order queued behind others (state 'blocked', Odoo 19+) has
      // nothing to unblock on its work center: Odoo would answer "It has
      // already been unblocked". Clear its queue instead and Odoo recomputes
      // it to Ready. A stopped work center is unblocked as before.
      final rows = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.workorder',
        'method': 'read',
        'args': [
          [workOrderId],
        ],
        'kwargs': {
          'fields': ['state', 'working_state'],
        },
      });
      final row = rows is List && rows.isNotEmpty ? rows.first : null;
      final queued =
          row is Map &&
          row['working_state'] != 'blocked' &&
          row['state'] == 'blocked';
      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.workorder',
        'method': queued ? 'write' : 'button_unblock',
        'args': queued
            ? [
                [workOrderId],
                {
                  'blocked_by_workorder_ids': [
                    [5, 0, 0],
                  ],
                },
              ]
            : [
                [workOrderId],
              ],
        'kwargs': {},
      });
      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Loads header information from a BOM (currently variant/product info).
  Future<Map<String, dynamic>?> loadBomHeader(int bomId) async {
    try {
      final result = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.bom',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', bomId],
          ],
        ],
        'kwargs': {
          'fields': ['product_tmpl_id'],
        },
      });

      if (result != null && result is List && result.isNotEmpty) {
        final productTmpl = result[0]['product_tmpl_id'] as List?;
        if (productTmpl == null || productTmpl.isEmpty) return null;

        final tmplId = productTmpl[0];

        final product = await CompanySessionManager.callKwWithCompany({
          'model': 'product.template',
          'method': 'search_read',
          'args': [
            [
              ['id', '=', tmplId],
            ],
          ],
          'kwargs': {
            'fields': ['product_variant_id'],
          },
        });

        if (product != null && product is List && product.isNotEmpty) {
          final variant = product[0]['product_variant_id'] as List?;
          return {
            'variant_id': variant != null ? variant[0] : 0,
            'variant_name': variant != null ? variant[1] : '',
          };
        }
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Loads detailed component lines of a BOM (uses `BomLineModel`).
  Future<List<BomLineModel>> loadBomComponents(int bomId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      final result = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.bom.line',
        'method': 'search_read',
        'args': [
          [
            ['bom_id', '=', bomId],
          ],
        ],
        'kwargs': {
          'fields': ['product_id', 'product_qty'],
        },
      });

      if (result == null) return [];

      return (result as List)
          .map((line) => BomLineModel.fromJson(line))
          .toList();
    } catch (e) {
      return [];
    }
  }

  /// Cancels the manufacturing order (`action_cancel`).
  Future<dynamic> cancelMo(int moId) async {
    try {
      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.production',
        'method': 'action_cancel',
        'args': [
          [moId],
        ],
        'kwargs': {},
      });

      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Confirms the manufacturing order (`action_confirm` — usually generates work orders).
  Future<dynamic> confirmMo(int moId) async {
    try {
      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.production',
        'method': 'action_confirm',
        'args': [
          [moId],
        ],
        'kwargs': {},
      });

      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Schedules the work orders on their work centers' calendars
  /// (`button_plan`), as the form's Plan button does. Each work order gets a
  /// start and end, one after the other along the blocked-by chain.
  ///
  /// Odoo's refusal (e.g. a work center with no working time) is thrown as it
  /// is, so the screen can show what Odoo said.
  Future<void> planMo(int moId) async {
    await CompanySessionManager.callKwWithCompany({
      'model': 'mrp.production',
      'method': 'button_plan',
      'args': [
        [moId],
      ],
      'kwargs': {},
    });
  }

  /// Clears the schedule set by [planMo] (`button_unplan`).
  Future<void> unplanMo(int moId) async {
    await CompanySessionManager.callKwWithCompany({
      'model': 'mrp.production',
      'method': 'button_unplan',
      'args': [
        [moId],
      ],
      'kwargs': {},
    });
  }

  /// Updates header fields of the manufacturing order.
  Future<dynamic> updateManufacturingDetails(
    Map<String, dynamic> updatedDetails,
    int id,
  ) async {
    try {
      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.production',
        'method': 'write',
        'args': [
          [id],
          updatedDetails,
        ],
        'kwargs': {},
      });

      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Creates a new work order (used when adding manual operations).
  Future<dynamic> updateWorkOrderDetails(
    Map<String, dynamic> updatedDetails,
  ) async {
    try {
      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'mrp.workorder',
        'method': 'create',
        'args': [updatedDetails],
        'kwargs': {},
      });

      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// *Unbuild*, as the order's own Unbuild button does it: an `mrp.unbuild`
  /// with the defaults that button gives (`button_unbuild`) — the order, its
  /// product and lot(s), its company, taken out of the location the order put
  /// the product in and back into the one it took the components from — then
  /// `action_validate`.
  ///
  /// [quantity] is how much to unbuild; left out, Odoo's own default: what the
  /// order produced, one for a serial number.
  ///
  /// `action_validate` unbuilds when the product is in stock in that quantity.
  /// When it is not — always the case for a product that is not tracked in
  /// inventory — it answers with the *Insufficient Quantity To Unbuild* wizard
  /// instead, which is handed back as [UnbuildNeedsConfirmation] for the user
  /// to answer ([confirmUnbuild] / [discardUnbuild]); the draft unbuild stays
  /// until then. Anything Odoo refuses comes back with its own message.
  Future<UnbuildOutcome> unbuildMo(dynamic moItem, {double? quantity}) async {
    try {
      final mo = moItem[0] as Map;
      final lotIds = _producedLotIds(mo);
      final qty = quantity ?? defaultUnbuildQuantity(mo);
      final create = await _call({
        'model': 'mrp.unbuild',
        'method': 'create',
        'args': [
          {
            'mo_id': mo['id'],
            'product_id': (mo['product_id'] is List)
                ? mo['product_id'][0]
                : null,
            'product_qty': qty,
            if (_many2oneId(mo['company_id']) != null)
              'company_id': _many2oneId(mo['company_id']),
            if (_many2oneId(mo['location_dest_id']) != null)
              'location_id': _many2oneId(mo['location_dest_id']),
            if (_many2oneId(mo['location_src_id']) != null)
              'location_dest_id': _many2oneId(mo['location_src_id']),
            // Odoo 20 replaced the single `lot_id` with the many2many
            // `lot_ids` (the MO's `lot_producing_ids`, as its own Unbuild
            // button defaults); up to 19 it is `lot_id`.
            if (await _hasField('mrp.unbuild', 'lot_ids'))
              'lot_ids': [
                [6, 0, lotIds],
              ]
            else
              'lot_id': MoLotInfo.primaryLotId(mo),
          },
        ],
        'kwargs': {},
      });

      final unbuildId = create is List && create.isNotEmpty
          ? create.first
          : create;
      if (unbuildId is! int) {
        return const UnbuildFailed('Could not create the unbuild order.');
      }

      final response = await _call({
        'model': 'mrp.unbuild',
        'method': 'action_validate',
        'args': [
          [unbuildId],
        ],
        'kwargs': {},
      });

      final question = UnbuildNeedsConfirmation.fromAction(
        response,
        unbuildId: unbuildId,
        productName: _many2oneName(mo['product_id']),
        locationName: _many2oneName(mo['location_dest_id']),
      );
      if (question != null) return question;
      return const UnbuildDone();
    } catch (e) {
      return UnbuildFailed(
        odooErrorMessage(
          e,
          fallback:
              'Could not unbuild the manufacturing order. Please try again.',
        ),
      );
    }
  }

  /// What Odoo fills an unbuild of [mo] with (`_compute_product_qty`): one
  /// for a serial number, else the quantity the order produced.
  static double defaultUnbuildQuantity(Map<dynamic, dynamic> mo) {
    if (mo['product_tracking'] == 'serial') return 1;
    final produced = mo['qty_produced'];
    if (produced is num && produced > 0) return produced.toDouble();
    final planned = mo['product_qty'];
    return planned is num ? planned.toDouble() : 1;
  }

  /// *Confirm* on the *Insufficient Quantity To Unbuild* wizard. The wizard's
  /// button does nothing but `unbuild_id.action_unbuild()`, so that is called.
  Future<UnbuildOutcome> confirmUnbuild(int unbuildId) async {
    try {
      await _call({
        'model': 'mrp.unbuild',
        'method': 'action_unbuild',
        'args': [
          [unbuildId],
        ],
        'kwargs': {},
      });
      return const UnbuildDone();
    } catch (e) {
      // Left as a draft it would sit in the unbuild list as if pending.
      await discardUnbuild(unbuildId);
      return UnbuildFailed(
        odooErrorMessage(
          e,
          fallback:
              'Could not unbuild the manufacturing order. Please try again.',
        ),
      );
    }
  }

  /// *Discard* on that wizard: the draft unbuild created for it goes again.
  Future<bool> discardUnbuild(int unbuildId) async {
    try {
      await _call({
        'model': 'mrp.unbuild',
        'method': 'unlink',
        'args': [
          [unbuildId],
        ],
        'kwargs': {},
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  static int? _many2oneId(dynamic value) =>
      value is List && value.isNotEmpty && value.first is int
      ? value.first as int
      : null;

  static String _many2oneName(dynamic value) =>
      value is List && value.length > 1 ? value[1].toString() : '';

  /// Ids of every lot/serial the order produced, whichever field this server
  /// reports them in (`lot_producing_id` up to 18, `lot_producing_ids` from 19).
  static List<int> _producedLotIds(Map<dynamic, dynamic> mo) {
    final many = mo['lot_producing_ids'];
    if (many is List) return many.whereType<int>().toList();
    final id = MoLotInfo.primaryLotId(mo);
    return id == null ? <int>[] : [id];
  }

  /// Creates and validates a scrap record (`stock.scrap`).
  ///
  /// `action_validate` has three possible outcomes, all of which are reported
  /// back distinctly:
  /// • `true` → the scrap is done
  /// • an `ir.actions.act_window` for `stock.warn.insufficient.qty.scrap` →
  ///   the record was created but there is not enough stock, so the user has
  ///   to confirm (see [confirmInsufficientScrap])
  /// • a raised `UserError` → surfaced with Odoo's own message
  Future<ScrapResult> scrapMo(Map<String, dynamic> moDetails) async {
    int? scrapId;
    try {
      // Odoo 20: a scrap is a `stock.move` (`is_scrap`), validated with
      // `action_scrap` — see ScrapMoveService.
      if (await _scrapIsMove) {
        final moves = ScrapMoveService(_call);
        final moveId = await moves.create(moDetails);
        if (moveId == null) {
          return const ScrapResult.failure(
            'Could not create the scrap record.',
          );
        }
        return moves.validate(moveId);
      }

      final create = await _call({
        'model': 'stock.scrap',
        'method': 'create',
        'args': [moDetails],
        'kwargs': {},
      });

      if (create is! int) {
        return const ScrapResult.failure('Could not create the scrap record.');
      }
      scrapId = create;

      final response = await _call({
        'model': 'stock.scrap',
        'method': 'action_validate',
        'args': [
          [scrapId],
        ],
        'kwargs': {},
      });

      if (response == true) return const ScrapResult.success();

      final warning = InsufficientScrapWarning.fromAction(
        response,
        scrapId: scrapId,
      );
      if (warning != null) return ScrapResult.insufficientQty(warning);

      return const ScrapResult.failure('Failed to scrap the product.');
    } catch (e) {
      return ScrapResult.failure(
        odooErrorMessage(e, fallback: 'Failed to scrap the product.'),
      );
    }
  }

  /// Confirms a scrap despite insufficient stock, through the Odoo wizard.
  Future<ScrapResult> confirmInsufficientScrap(
    InsufficientScrapWarning warning,
  ) async {
    if (await _scrapIsMove) return ScrapMoveService(_call).confirm(warning);

    try {
      final wizardId = await _call({
        'model': 'stock.warn.insufficient.qty.scrap',
        'method': 'create',
        'args': [
          {
            'scrap_id': warning.scrapId,
            if (warning.productId != null) 'product_id': warning.productId,
            if (warning.locationId != null) 'location_id': warning.locationId,
            'product_uom_name': warning.uomName,
            'quantity': warning.quantity,
          },
        ],
        'kwargs': {},
      });

      if (wizardId is! int) {
        return const ScrapResult.failure('Could not confirm the scrap.');
      }

      await _call({
        'model': 'stock.warn.insufficient.qty.scrap',
        'method': 'action_done',
        'args': [
          [wizardId],
        ],
        'kwargs': {},
      });

      return const ScrapResult.success();
    } catch (e) {
      return ScrapResult.failure(
        odooErrorMessage(e, fallback: 'Could not confirm the scrap.'),
      );
    }
  }

  /// Drops the draft scrap the user decided not to confirm.
  ///
  /// Matches `stock.warn.insufficient.qty.scrap.action_cancel`, which unlinks
  /// the scrap that was created just before the warning was raised.
  Future<bool> discardScrap(int scrapId) async {
    if (await _scrapIsMove) return ScrapMoveService(_call).discard(scrapId);

    try {
      await _call({
        'model': 'stock.scrap',
        'method': 'unlink',
        'args': [
          [scrapId],
        ],
        'kwargs': {},
      });
      return true;
    } catch (e) {
      return false;
    }
  }
}
