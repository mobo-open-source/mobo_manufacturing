import 'package:shared_preferences/shared_preferences.dart';

import '../../../../WorkOrders/model/work_order.dart';
import '../../../../core/company/session/company_session_manager.dart';
import '../../../../shared/utils/odoo_fields.dart';
import '../../MoForm/models/bom.dart';
import '../../MoForm/models/product.dart';
import '../../MoForm/models/user_model.dart';
import '../model/bom_model.dart';

/// Service layer responsible for all Odoo RPC calls related to the MO (Manufacturing Order) list and creation screen.
///
/// Handles:
/// - Loading reference data (products, BOMs, users, activity types)
/// - Fetching BOM details, components, and related work orders
/// - Creating new manufacturing orders with moves and work orders
/// - Scheduling mail activities
class MoListService {
  int? userId;
  int? companyId;
  String url = '';

  /// Sends one `call_kw` payload to Odoo. Injectable so the RPC layer can be
  /// faked in unit tests; defaults to the signed-in company session.
  final Future<dynamic> Function(Map<String, dynamic> payload) _call;

  /// Whether a model exposes a field on the connected server (see [OdooFields]).
  final Future<bool> Function(String model, String field) _hasField;

  MoListService({
    Future<dynamic> Function(Map<String, dynamic> payload)? call,
    Future<bool> Function(String model, String field)? hasField,
  }) : _call =
           call ??
           ((payload) => CompanySessionManager.callKwWithCompany(payload)),
       _hasField = hasField ?? OdooFields.has;

  /// Initializes the Odoo client/session using current company session.
  /// Throws exception if no active session exists.
  Future<void> initializeClient() async {
    final session = await CompanySessionManager.getCurrentSession();
    if (session == null) throw Exception("No active session");
  }

  /// Loads basic header info for a given BOM ID.
  /// Retrieves the related product variant (variant_id and name) and the
  /// quantity the BOM yields (`bom_qty`), which the component quantities are
  /// defined against.
  ///
  /// Returns null if BOM not found or product template has no variant.
  Future<Map<String, dynamic>?> loadBomHeader(int bomId) async {
    try {
      final result = await _call({
        'model': 'mrp.bom',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', bomId],
          ],
        ],
        'kwargs': {
          'fields': ['product_tmpl_id', 'product_id', 'product_qty'],
        },
      });

      if (result != null && result is List && result.isNotEmpty) {
        final productTmpl = result[0]['product_tmpl_id'] as List?;
        if (productTmpl == null || productTmpl.isEmpty) return null;

        // A BoM made for one variant produces that variant, as Odoo sets it
        // when such a BoM is picked; only a BoM of the whole template falls
        // back to the template's first variant.
        final bomVariant = result[0]['product_id'];
        if (bomVariant is List && bomVariant.isNotEmpty) {
          final bomQty = (result[0]['product_qty'] as num?)?.toDouble();
          return {
            'variant_id': bomVariant[0],
            'variant_name': bomVariant.length > 1 ? bomVariant[1] : '',
            'bom_qty': bomQty != null && bomQty > 0 ? bomQty : 1.0,
          };
        }

        final tmplId = productTmpl[0];

        final product = await _call({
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
          final bomQty = (result[0]['product_qty'] as num?)?.toDouble();
          return {
            'variant_id': variant != null ? variant[0] : 0,
            'variant_name': variant != null ? variant[1] : '',
            'bom_qty': bomQty != null && bomQty > 0 ? bomQty : 1.0,
          };
        }
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Loads work orders/operations defined in the BOM's routing.
  ///
  /// Returns list of WorkOrder objects with operation name, workcenter, expected duration, etc.
  /// Returns empty list if BOM has no operations or on error.
  Future<List<WorkOrder>> loadWorkOrdersByBom(int bomId) async {
    try {
      final bomResult = await _call({
        'model': 'mrp.bom',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', bomId],
          ],
        ],
        'kwargs': {
          'fields': ['operation_ids'],
        },
      });

      if (bomResult == null || bomResult.isEmpty) return [];

      final List operationIds = (bomResult[0]['operation_ids'] as List?) ?? [];

      if (operationIds.isEmpty) return [];

      final operations = await _call({
        'model': 'mrp.routing.workcenter',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', operationIds],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name', 'workcenter_id', 'time_cycle_manual'],
        },
      });

      if (operations == null) return [];

      return (operations as List).map((op) {
        final wc = op['workcenter_id'] as List?;

        return WorkOrder(
          id: op['id'],
          operation: op['name'] ?? '',
          workCenter: wc != null ? wc[1] : '',
          workCenterId: wc != null ? wc[0] : 0,
          expectedDuration: (op['time_cycle_manual'] ?? 0).toDouble(),
          realDuration: 0.0,
          status: 'ready',
          product: '',
          quantity: 0,
        );
      }).toList();
    } catch (e) {
      return [];
    }
  }

  /// Loads all component lines (mrp.bom.line) for a given BOM ID.
  ///
  /// Returns list of BomLineModel objects (product + quantity to consume).
  Future<List<BomLineModel>> loadBomComponents(int bomId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      final result = await _call({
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

  /// Loads all available products (product.product) from Odoo.
  ///
  /// Used to populate product selection dropdowns in MO creation.
  Future<List<Product>> loadProducts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final productItems =
          await _call({
                'model': 'product.product',
                'method': 'search_read',
                'args': [[]],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (productItems != null) {
        return productItems.map((item) => Product.fromJson(item)).toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Loads all Bills of Materials (mrp.bom) available in the system.
  Future<List<Bom>> loadBom() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final bomDetails =
          await _call({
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

  /// Loads all Odoo users (res.users) — typically for responsible person selection.
  Future<List<UserModel>> loadUsers() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final userDetails =
          await _call({
                'model': 'res.users',
                'method': 'search_read',
                'args': [[]],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (userDetails != null) {
        return userDetails.map((item) => UserModel.fromJson(item)).toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Creates a new Manufacturing Order (mrp.production) with raw moves and work orders.
  ///
  /// Expects moData map with:
  /// - 'moCreate': base fields for mrp.production
  /// - 'productData': list of raw material moves
  /// - 'workOrderData': list of work orders to create
  ///
  /// Returns true once the order is created. When Odoo refuses it — a missing
  /// required field, a quantity it will not accept — or the request cannot be
  /// made, the error is thrown as it is, so the screen can tell the user what
  /// Odoo said instead of only that it failed (see `odooErrorMessage`).
  Future<bool> createNewManufacturingOrder(moData) async {
    // Odoo derives the components, the finished and by-product moves and the
    // work orders (with their operation, sequence and a duration scaled to the
    // quantity) from product + BoM + quantity. With nothing edited by hand,
    // send just that rather than a client-side copy that drifts from it.
    if (moData['useBomDefaults'] == true) {
      await _call({
        'model': 'mrp.production',
        'method': 'create',
        'args': [moData['moCreate']],
        'kwargs': {},
      });
      return true;
    }

    final moveRawIds = (moData['productData'] as List).map((prod) {
      return [
        0,
        0,
        {
          'product_id': prod['product_id'],
          'product_uom_qty': prod['product_uom_qty'],
        },
      ];
    }).toList();

    final workOrderData = moData['workOrderData'] as List;

    // `mrp.workorder.product_uom_id` is a required stored field on 17/18, a
    // read-only related one on 19 and gone on 20 (the unit is `uom_id`, a
    // related field). `create()` rejects an unknown key outright, so on 20 the
    // whole order would fail. Send it only where the server has it, and as the
    // unit the MO itself ends up with rather than a hard-coded id.
    final sendWorkOrderUom =
        workOrderData.isNotEmpty &&
        await _hasField('mrp.workorder', 'product_uom_id');
    final workOrderUom = sendWorkOrderUom
        ? await _manufacturingUomId(moData['moCreate'])
        : null;

    final workOrderIds = workOrderData.map((mo) {
      return [
        0,
        0,
        {
          'name': mo['name'],
          'workcenter_id': mo['workcenter_id'],
          if (mo['operation_id'] != null) 'operation_id': mo['operation_id'],
          // Left out for a BoM operation, so Odoo computes it for the quantity.
          if (mo['duration_expected'] != null)
            'duration_expected': mo['duration_expected'],
          if (sendWorkOrderUom)
            'product_uom_id': workOrderUom ?? mo['product_uom_id'],
        },
      ];
    }).toList();
    final moCreateData = {
      ...moData['moCreate'],
      'move_raw_ids': moveRawIds,
      'workorder_ids': workOrderIds,
    };

    await _call({
      'model': 'mrp.production',
      'method': 'create',
      'args': [moCreateData],
      'kwargs': {},
    });

    return true;
  }

  /// The unit a new MO is created in: its BoM's (`product_uom_id`, which Odoo
  /// copies onto the order) or, with no BoM, the product's. Returns null when
  /// neither can be read, so the caller falls back to what the form supplied.
  ///
  /// Only called on servers that still have `mrp.workorder.product_uom_id`
  /// (17-19), where the BoM field is still called `product_uom_id`.
  Future<int?> _manufacturingUomId(moCreate) async {
    try {
      int? firstId(dynamic many2one) =>
          many2one is List && many2one.isNotEmpty && many2one.first is int
          ? many2one.first as int
          : null;

      final bomId = moCreate['bom_id'];
      if (bomId is int) {
        final bom = await _call({
          'model': 'mrp.bom',
          'method': 'read',
          'args': [
            [bomId],
            ['product_uom_id'],
          ],
          'kwargs': {},
        });
        final uom = bom is List && bom.isNotEmpty
            ? firstId(bom.first['product_uom_id'])
            : null;
        if (uom != null) return uom;
      }

      final productId = moCreate['product_id'];
      if (productId is int) {
        final product = await _call({
          'model': 'product.product',
          'method': 'read',
          'args': [
            [productId],
            ['uom_id'],
          ],
          'kwargs': {},
        });
        return product is List && product.isNotEmpty
            ? firstId(product.first['uom_id'])
            : null;
      }
    } catch (_) {
      // Fall through to the form's value.
    }
    return null;
  }

  /// Loads all activity types (mail.activity.type) for scheduling follow-ups.
  Future<List<dynamic>> loadActivityType() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;

      final activityType = await _call({
        'model': 'mail.activity.type',
        'method': 'search_read',
        'args': [[]],
        'kwargs': {},
      });

      if (activityType != null && activityType is List) {
        return activityType;
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  /// Schedules one or more mail activities using mail.activity.schedule wizard.
  ///
  /// Expects `details` map matching the wizard's create values.
  /// Calls both create + action_schedule_activities in sequence.
  Future<bool> schedule(details) async {
    try {
      final createResponse = await _call({
        'model': 'mail.activity.schedule',
        'method': 'create',
        'args': [details],
        'kwargs': {},
      });

      if (createResponse != null) {
        // `action_schedule_activities` returns None on every version (17-20),
        // so a non-null check reported every scheduled activity as a failure.
        // A failure raises, which the catch below turns into false.
        await _call({
          'model': 'mail.activity.schedule',
          'method': 'action_schedule_activities',
          'args': [
            [createResponse],
          ],
          'kwargs': {},
        });

        return true;
      }

      return false;
    } catch (e) {
      return false;
    }
  }
}
