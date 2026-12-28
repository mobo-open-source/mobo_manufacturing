import 'package:shared_preferences/shared_preferences.dart';

import '../../core/company/session/company_session_manager.dart';
import '../../shared/utils/odoo_fields.dart';
import '../pages/MoForm/models/mo_lot_info.dart';
import 'mo_delay_support.dart';
import 'mo_filters.dart';

/// Core service for all Odoo RPC operations related to Manufacturing Orders (mrp.production).
///
/// Handles:
/// - Counting and fetching paginated/filtered MO lists
/// - Loading single MO details and related records (moves, scraps, unbuilds)
/// - CRUD operations on MO lines (add/update/delete raw material moves)
/// - Work order control (start, pause, stop)
/// - MO updates, unbuild, and scrap actions
class ManufacturingOrderService {
  int? userId;
  int? companyId;
  String url = '';

  /// Sends one `call_kw` payload to Odoo. Injectable so the RPC layer can be
  /// faked in unit tests; defaults to the signed-in company session.
  final Future<dynamic> Function(Map<String, dynamic> payload) _call;

  ManufacturingOrderService({
    Future<dynamic> Function(Map<String, dynamic> payload)? call,
  }) : _call =
           call ??
           ((payload) => CompanySessionManager.callKwWithCompany(payload));

  final MoDelaySupport _delaySupport = MoDelaySupport();

  /// Whether the *Delays* filter should use `is_delayed`; only asked of the
  /// server when that filter is actually in use.
  Future<bool> _hasIsDelayedFor(List<String> filters) =>
      filters.contains('delays')
      ? _delaySupport.hasIsDelayed(_call)
      : Future.value(false);

  /// Initializes Odoo session using current company context.
  /// Throws exception if no active session is found.
  Future<void> initializeClient() async {
    final session = await CompanySessionManager.getCurrentSession();
    if (session == null) throw Exception("No active session");
  }

  /// Returns total count of Manufacturing Orders matching current search & filters.
  ///
  /// Used for pagination UI (total pages calculation).
  /// Supports search across name/state/product/BOM and various status filters.
  Future<int> fetchManufacturingOrdersCount(
    int page,
    int itemsPerPage, {
    String searchTerm = '',
    String selectedView = "list",
    List<String> selectedFilters = const [],
  }) async {
    try {
      final offset = page * itemsPerPage;
      List<dynamic> domain = [];

      // Search domain (case-insensitive partial match)
      if (searchTerm.isNotEmpty) {
        domain = [
          '|',
          '|',
          '|',
          ['name', 'ilike', searchTerm],
          ['state', 'ilike', searchTerm],
          ['product_id', 'ilike', searchTerm],
          ['bom_id', 'ilike', searchTerm],
        ];
      }

      // What Odoo's own action lists, then the filter sheet's alternatives
      // (see `mo_filters.dart`).
      domain.addAll(manufacturingOrderBaseDomain);
      domain.addAll(
        manufacturingOrderFilterDomain(
          selectedFilters,
          hasIsDelayed: await _hasIsDelayedFor(selectedFilters),
        ),
      );

      final kwargs = <String, dynamic>{};

      if (selectedView != "calendar") {
        kwargs['limit'] = itemsPerPage;
        kwargs['offset'] = offset;
      } else {}
      final count = await _call({
        'model': 'mrp.production',
        'method': 'search_count',
        'args': [domain],
        'kwargs': {},
      });
      return count as int? ?? 0;
    } catch (e) {
      return 0;
    }
  }

  /// Fetches paginated list of Manufacturing Orders with applied search & filters.
  ///
  /// Returns list of MO records as maps (full fields unless limited).
  /// Throws exception on failure (unlike count method).
  Future<List<Map<String, dynamic>>> fetchManufacturingOrders(
    int page,
    int itemsPerPage, {
    String searchTerm = '',
    String selectedView = "list",
    List<String> selectedFilters = const [],
    String? order,
  }) async {
    try {
      final offset = page * itemsPerPage;
      List<dynamic> domain = [];

      // Same search & filter domain logic as count method
      if (searchTerm.isNotEmpty) {
        domain = [
          '|',
          '|',
          '|',
          ['name', 'ilike', searchTerm],
          ['state', 'ilike', searchTerm],
          ['product_id', 'ilike', searchTerm],
          ['bom_id', 'ilike', searchTerm],
        ];
      }

      domain.addAll(manufacturingOrderBaseDomain);
      domain.addAll(
        manufacturingOrderFilterDomain(
          selectedFilters,
          hasIsDelayed: await _hasIsDelayedFor(selectedFilters),
        ),
      );
      // No order is Odoo's own: starred first, then the earliest start.
      final kwargs = <String, dynamic>{if (order != null) 'order': order};

      // A page size of 0 means "everything" (the calendar and graph load every
      // order). Odoo 17-19 read `limit: 0` as no limit, but Odoo 20's Query
      // emits `LIMIT 0` and the server returns no rows at all — so the paging
      // keys are only sent for a real page.
      if (selectedView != "calendar" && itemsPerPage > 0) {
        kwargs['limit'] = itemsPerPage;
        kwargs['offset'] = offset;
      }

      final moItems = await _call({
        'model': 'mrp.production',
        'method': 'search_read',
        'args': [domain],
        'kwargs': kwargs,
      });

      return List<Map<String, dynamic>>.from(moItems ?? []);
    } catch (e) {
      throw Exception("Failed to fetch Manufacturing Orders: $e");
    }
  }

  /// Loads full details of a single Manufacturing Order by ID.
  Future<List<dynamic>> loadMo(int moId) async {
    try {
      final moItems =
          await _call({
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

  /// Fetches detailed info for a single product (product.product).
  Future<List<dynamic>> loadProductDetails(int id) async {
    final prefs = await SharedPreferences.getInstance();
    userId = prefs.getInt('userId') ?? 0;

    final productItems = await _call({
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

  /// Loads stock move lines related to a specific move (stock.move.line).
  Future<List<dynamic>> loadProductsMoveLine(int id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      final productItems =
          await _call({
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

  /// Loads scrap records linked to a Manufacturing Order.
  Future<List<dynamic>> loadStockScrap(int id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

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

  /// Loads unbuild orders (mrp.unbuild) related to a Manufacturing Order.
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
        return unbuildItems;
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  /// Adds a new raw material line (move_raw_ids) to an existing MO.
  Future<int?> addProductToLine(
    int moId,
    int productId,
    String productName,
    double toConsume,
    double quantity,
    int moProductId,
  ) async {
    try {
      final result = await _call({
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
                  'quantity': quantity,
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

  /// Updates an existing stock move (raw material line).
  ///
  /// `name` is only sent where the server still has it — Odoo 19 removed it
  /// from `stock.move`, and an unknown key makes `write()` reject the whole
  /// payload. See [OdooFields].
  Future<bool> updateProductMove(
    int moveId,
    int productId,
    String productName,
    double quantity,
    double toConsume,
  ) async {
    try {
      final values = <String, dynamic>{
        'product_id': productId,
        'quantity': quantity,
        'product_uom_qty': toConsume,
      };
      if (await OdooFields.has('stock.move', 'name')) {
        values['name'] = productName;
      }

      final response = await _call({
        'model': 'stock.move',
        'method': 'write',
        'args': [
          [moveId],
          values,
        ],
        'kwargs': {},
      });
      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Marks a stock move as picked/consumed or un-picked.
  Future<bool> updateConsume(int moveId, bool consume) async {
    try {
      final response = await _call({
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

  /// Deletes a stock move (raw material line) from MO.
  Future<bool> deleteProductMove(int moveId) async {
    try {
      final response = await _call({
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

  /// Starts a work order (sets to in-progress).
  Future<dynamic> startWorkOrder(int moId, int workOrderId) async {
    try {
      // Odoo 18+ `button_start` returns None, not True, so success is "no
      // exception" rather than a non-null response.
      await _call({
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

  /// Finishes/completes a work order.
  Future<dynamic> stopWorkOrder(int moId, int workOrderId) async {
    try {
      final response = await _call({
        'model': 'mrp.workorder',
        'method': 'button_finish',
        'args': [
          [workOrderId],
        ],
        'kwargs': {},
      });
      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Pauses a work order (sets to pending).
  Future<dynamic> pauseWorkOrder(int moId, int workOrderId) async {
    try {
      // Odoo 18+ `button_pending` returns None, not True, so success is "no
      // exception" rather than a non-null response.
      await _call({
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

  /// Blocks a work order with a loss reason (productivity loss entry).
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
            'workorder_id': workOrderId,
            'workcenter_id': workCenterId,
            'production_id': moId,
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

  /// Unblocks a previously blocked work order.
  Future<dynamic> unblockWorkOrder(
    int moId,
    int workOrderId,
    int workCenterId,
  ) async {
    try {
      final response = await _call({
        'model': 'mrp.workorder',
        'method': 'button_unblock',
        'args': [
          [workOrderId],
        ],
        'kwargs': {},
      });

      return response != null;
    } catch (e) {
      return false;
    }
  }

  /// Updates main fields of a Manufacturing Order.
  Future<dynamic> updateManufacturingDetails(
    Map<String, dynamic> updatedDetails,
    int id,
  ) async {
    try {
      final response = await _call({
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

  /// Creates and validates an unbuild order (mrp.unbuild) for the given MO.
  Future<dynamic> unbuildMo(dynamic moId) async {
    try {
      final create = await _call({
        'model': 'mrp.unbuild',
        'method': 'create',
        'args': [
          {
            'mo_id': moId['id'],
            'product_id': (moId['product_id'] is List)
                ? moId['product_id'][0]
                : null,
            'product_qty': moId['product_qty'],
            // `lot_producing_id` up to Odoo 18, `lot_producing_ids` on 19.
            'lot_id': MoLotInfo.primaryLotId(moId),
          },
        ],
        'kwargs': {},
      });

      if (create != null) {
        final response = await _call({
          'model': 'mrp.unbuild',
          'method': 'action_validate',
          'args': [
            [create],
          ],
          'kwargs': {},
        });

        return response != null;
      }

      return false;
    } catch (e) {
      return false;
    }
  }

  /// Creates and validates a scrap record (stock.scrap) linked to the MO.
  Future<dynamic> scrapMo(moDetails) async {
    try {
      final create = await _call({
        'model': 'stock.scrap',
        'method': 'create',
        'args': [moDetails],
        'kwargs': {},
      });

      if (create != null) {
        final response = await _call({
          'model': 'stock.scrap',
          'method': 'action_validate',
          'args': [
            [create],
          ],
          'kwargs': {},
        });

        return response != null;
      }

      return false;
    } catch (e) {
      return false;
    }
  }
}
