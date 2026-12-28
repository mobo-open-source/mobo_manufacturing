import 'package:intl/intl.dart';

import '../../MO/pages/MoForm/service/mo_production_service.dart' show OdooCall;
import '../../core/company/session/company_session_manager.dart';
import '../../shared/models/scrap_result.dart';
import '../../shared/utils/odoo_error.dart';
import '../../shared/utils/odoo_fields.dart';
import '../model/scrap.dart';
import 'scrap_filters.dart';
import 'scrap_move_service.dart';

/// Service layer for all Odoo RPC operations related to Scrap records (stock.scrap).
///
/// Handles:
/// - Loading reference data (products, manufacturing orders, companies)
/// - Paginated fetching of scrap items with search/filter support
/// - Loading single scrap form/details
/// - Validating, confirming (with insufficient qty warning), updating scrap records
///
/// Odoo 20 removed `stock.scrap` (a scrap is now a `stock.move` flagged
/// `is_scrap`); there every record method below hands over to
/// [ScrapMoveService], which returns the same record shape, so the screens do
/// not care which server they talk to.
class ScrapService {
  int? userId;
  int? companyId;
  String url = '';

  final OdooCall _call;
  final Future<bool> Function(String model, String field) _hasField;

  ScrapService({
    OdooCall? call,
    Future<bool> Function(String model, String field)? hasField,
  }) : _call =
           call ??
           ((payload) => CompanySessionManager.callKwWithCompany(payload)),
       _hasField = hasField ?? OdooFields.has;

  /// True on Odoo 20, where scraps are `stock.move` records.
  Future<bool> get _usesMoves => ScrapMoveService.isAvailable(_hasField);

  /// Fixed page size used for pagination across the app
  static const int itemsPerPage = 40;

  /// Initializes the Odoo client/session using current company context.
  /// Throws exception if no active session exists.
  Future<void> initializeClient() async {
    final session = await CompanySessionManager.getCurrentSession();
    if (session == null) throw Exception("No active session");
  }

  /// Fields fetched for a single scrap record.
  ///
  /// `tracking` (related to `product_id.tracking`) and `lot_id` are what drive
  /// the Lot/Serial field, exactly like the Odoo form view does.
  static const List<String> scrapFields = [
    'id',
    'name',
    'scrap_qty',
    'state',
    'product_id',
    'date_done',
    'production_id',
    'origin',
    'company_id',
    'should_replenish',
    'tracking',
    'lot_id',
    // The list groups by these; without them every group key was empty.
    'location_id',
    'scrap_location_id',
  ];

  /// Loads product data (id + name + tracking) for dropdowns/filters.
  ///
  /// `tracking` is needed so the form knows whether to ask for a lot/serial.
  /// Services are excluded — they cannot be scrapped. (Odoo's own domain is
  /// `type = 'consu'`, but the meaning of that value changed in 18.0, so
  /// excluding services is the version-safe equivalent.)
  ///
  /// Returns list of maps or null on failure/error.
  Future<List<Map<String, dynamic>>?> loadProduct() async {
    final response = await CompanySessionManager.callKwWithCompany({
      'model': 'product.product',
      'method': 'search_read',
      'args': [
        [
          ['type', '!=', 'service'],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'name', 'tracking'],
      },
    });
    if (response is List) {
      return List<Map<String, dynamic>>.from(response);
    } else {
      return null;
    }
  }

  /// Loads minimal MO data (id + name) for reference/filtering.
  ///
  /// Returns list of maps or null on failure.
  Future<List<Map<String, dynamic>>?> loadMo() async {
    final response = await CompanySessionManager.callKwWithCompany({
      'model': 'mrp.production',
      'method': 'search_read',
      'args': [],
      'kwargs': {
        'fields': ['id', 'name'],
      },
    });
    if (response is List) {
      return List<Map<String, dynamic>>.from(response);
    } else {
      return null;
    }
  }

  /// Loads minimal company data (id + name) — usually for context/display.
  ///
  /// Returns list of maps or null on failure.
  Future<List<Map<String, dynamic>>?> loadCompany() async {
    final response = await CompanySessionManager.callKwWithCompany({
      'model': 'res.company',
      'method': 'search_read',
      'args': [],
      'kwargs': {
        'fields': ['id', 'name'],
      },
    });
    if (response is List) {
      return List<Map<String, dynamic>>.from(response);
    } else {
      return null;
    }
  }

  /// The domain of the Scrap list on Odoo 17-19 (`stock.scrap`) — the same
  /// rules as [ScrapMoveService.listDomain] has on Odoo 20, where a scrap is a
  /// move. One definition for the list and for the dashboard's counts.
  static List<dynamic> listDomain({
    String? search,
    int? productId,
    DateTime? date,
    List<String>? filter = const [],
  }) {
    List<dynamic> domain = [];

    // Search domain
    if (search != null && search.trim().isNotEmpty) {
      final term = search.trim();
      domain = [
        ['name', 'ilike', term],
      ];
    }

    // Status filters (draft/done): alternatives, as in Odoo's search view — a
    // scrap is never both, so asking for both lists both kinds.
    final stateLeaf = scrapStateLeaf(filter);
    if (stateLeaf != null) domain.add(stateLeaf);

    // Product filter
    if (productId != null) {
      domain.add(['product_id', '=', productId]);
    }

    // Single date filter (date_done within the day)
    if (date != null) {
      final from = DateFormat('yyyy-MM-dd 00:00:00').format(date);
      final to = DateFormat('yyyy-MM-dd 23:59:59').format(date);
      domain.add(['date_done', '>=', from]);
      domain.add(['date_done', '<=', to]);
    }

    return domain;
  }

  /// Main method to fetch paginated scrap items with optional filters.
  ///
  /// Returns tuple: (list of ScrapItem, total count)
  /// - Supports search, product filter, single date filter, status filters
  /// - Client-side grouping is not applied here (handled in BLoC)
  Future<(List<ScrapItem>, int)> loadScrap({
    required int page,
    String? search,
    int? productId,
    DateTime? date,
    List<String>? filter = const [],
    String? group,
  }) async {
    final offset = page * itemsPerPage;

    if (await _usesMoves) {
      final moves = ScrapMoveService(_call);
      final moveDomain = ScrapMoveService.listDomain(
        search: search,
        productId: productId,
        date: date,
        filter: filter,
      );
      final rows = await moves.search(
        moveDomain,
        limit: itemsPerPage,
        offset: offset,
      );
      return (
        rows.map<ScrapItem>((json) => ScrapItem.fromJson(json)).toList(),
        await moves.count(moveDomain),
      );
    }

    final domain = listDomain(
      search: search,
      productId: productId,
      date: date,
      filter: filter,
    );

    // Fetch paginated records
    final records = await CompanySessionManager.callKwWithCompany({
      'model': 'stock.scrap',
      'method': 'search_read',
      'args': [domain],
      'kwargs': {
        'fields': scrapFields,
        'limit': itemsPerPage,
        'offset': offset,
      },
    });

    // Get total count for pagination
    final total =
        await CompanySessionManager.callKwWithCompany({
              'model': 'stock.scrap',
              'method': 'search_count',
              'args': [domain],
              'kwargs': {},
            })
            as int? ??
        0;

    final List<ScrapItem> items = (records ?? [])
        .map<ScrapItem>((json) => ScrapItem.fromJson(json))
        .toList();

    return (items, total);
  }

  /// Loads full details of a single scrap record for form/display.
  ///
  /// Returns list of maps (usually one item) or null on failure.
  Future<List<Map<String, dynamic>>?> loadScrapForm(int scrapId) async {
    if (await _usesMoves) {
      final record = await ScrapMoveService(_call).readOne(scrapId);
      return record == null ? [] : [record];
    }

    final response = await CompanySessionManager.callKwWithCompany({
      'model': 'stock.scrap',
      'method': 'search_read',
      'args': [
        [
          ['id', '=', scrapId],
        ],
      ],
      'kwargs': {'fields': scrapFields},
    });

    if (response is List) {
      return List<Map<String, dynamic>>.from(response);
    } else {
      return null;
    }
  }

  /// Validates a scrap record (marks as done / processes stock move).
  ///
  /// Maps the three possible Odoo outcomes onto [ScrapResult]:
  /// • `true` → done
  /// • a `stock.warn.insufficient.qty.scrap` action → needs confirmation
  /// • a raised `UserError` (e.g. a missing lot) → its message is passed on
  Future<ScrapResult> validateScrap(
    int scrapId, {
    String productName = '',
  }) async {
    if (await _usesMoves) {
      return ScrapMoveService(
        _call,
      ).validate(scrapId, productName: productName);
    }

    try {
      final response = await CompanySessionManager.callKwWithCompany({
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
        productName: productName,
      );
      if (warning != null) return ScrapResult.insufficientQty(warning);

      return const ScrapResult.failure('Failed to validate the scrap.');
    } catch (e) {
      return ScrapResult.failure(
        odooErrorMessage(e, fallback: 'Failed to validate the scrap.'),
      );
    }
  }

  /// Confirms a scrap despite insufficient stock, through the Odoo wizard.
  Future<ScrapResult> confirmScrap(InsufficientScrapWarning warning) async {
    if (await _usesMoves) return ScrapMoveService(_call).confirm(warning);

    try {
      final wizardId = await CompanySessionManager.callKwWithCompany({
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

      await CompanySessionManager.callKwWithCompany({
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

  /// Updates fields of an existing scrap record.
  Future<ScrapResult> updateScrap(
    int scrapId,
    Map<String, dynamic> details,
  ) async {
    if (await _usesMoves) {
      return ScrapMoveService(_call).update(scrapId, details);
    }

    try {
      await CompanySessionManager.callKwWithCompany({
        'model': 'stock.scrap',
        'method': 'write',
        'args': [
          [scrapId],
          details,
        ],
        'kwargs': {},
      });

      return const ScrapResult.success();
    } catch (e) {
      return ScrapResult.failure(
        odooErrorMessage(e, fallback: 'Failed to update scrap.'),
      );
    }
  }
}
