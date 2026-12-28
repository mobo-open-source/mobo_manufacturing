import 'package:intl/intl.dart';

import '../../MO/pages/MoForm/service/mo_production_service.dart' show OdooCall;
import '../../shared/models/scrap_result.dart';
import '../../shared/utils/odoo_error.dart';
import 'scrap_filters.dart';

/// Scrap on Odoo 20, where the `stock.scrap` model no longer exists.
///
/// A scrap is now a plain `stock.move` flagged `is_scrap` (see
/// `stock.move.action_scrap` and the `stock.view_scrap_move_form` view); the
/// mrp button is `mrp.production.action_scrap`, which opens that form with
/// `default_is_scrap`, `default_production_id` and the location defaults this
/// class reproduces. Up to Odoo 19 the same job is done by `stock.scrap`, which
/// [ScrapService] and `MoFormService` keep talking to.
///
/// Rather than teach every screen a second record shape, this class reads
/// scrap moves **back into the `stock.scrap` shape the screens already parse**
/// (see [normalize]) and translates the few values the screens write.
///
/// | `stock.scrap` (17-19) | `stock.move` (20) |
/// |---|---|
/// | `name` | `reference` (only set once validated) |
/// | `scrap_qty` | `quantity` |
/// | `date_done` | `date` (only meaningful when done) |
/// | `production_id` | `production_id` / `raw_material_production_id` |
/// | `lot_id` (many2one) | `lot_ids` (many2many) |
/// | `tracking` | `has_tracking` |
/// | `should_replenish` | `should_replenish_scrapped` |
/// | `scrap_location_id` | `location_dest_id` |
/// | `action_validate()` → `True` | `action_scrap()` → ids of the move |
/// | wizard `scrap_id` / `default_scrap_id` | `scrap_move_id` / `default_scrap_move_id` |
class ScrapMoveService {
  final OdooCall _call;

  ScrapMoveService(this._call);

  /// Whether this server keeps scraps as `stock.move` records.
  ///
  /// Detected rather than version-checked: `stock.move.is_scrap` exists only on
  /// Odoo 20 (17-19 have `scrapped` / `scrap_id` for the same purpose, and a
  /// `stock.scrap` model). [hasField] is `OdooFields.has`, which caches its
  /// answer per session and is cleared when the account changes.
  static Future<bool> isAvailable(
    Future<bool> Function(String model, String field) hasField,
  ) => hasField('stock.move', 'is_scrap');

  /// Fields read for a scrap move.
  static const List<String> fields = [
    'id',
    'reference',
    'quantity',
    'state',
    'product_id',
    'date',
    'production_id',
    'raw_material_production_id',
    'origin',
    'company_id',
    'should_replenish_scrapped',
    'has_tracking',
    'lot_ids',
    'location_id',
    'location_dest_id',
  ];

  /// `stock.stock_scrapped_moves_action`'s own domain.
  static const List<dynamic> _scrapOnly = ['is_scrap', '=', true];

  /// Domain for the scrap list, mirroring what `ScrapService.loadScrap` builds
  /// for `stock.scrap`.
  static List<dynamic> listDomain({
    String? search,
    int? productId,
    DateTime? date,
    List<String>? filter,
  }) {
    final domain = <dynamic>[_scrapOnly];

    final term = search?.trim() ?? '';
    if (term.isNotEmpty) domain.add(['reference', 'ilike', term]);

    final stateLeaf = scrapStateLeaf(filter);
    if (stateLeaf != null) domain.add(stateLeaf);

    if (productId != null) domain.add(['product_id', '=', productId]);

    if (date != null) {
      domain.add([
        'date',
        '>=',
        DateFormat('yyyy-MM-dd 00:00:00').format(date),
      ]);
      domain.add([
        'date',
        '<=',
        DateFormat('yyyy-MM-dd 23:59:59').format(date),
      ]);
    }
    return domain;
  }

  /// Scraps of one manufacturing order — `mrp.production.action_see_move_scrap`'s
  /// domain. A scrapped component hangs off `raw_material_production_id`, a
  /// scrapped finished product off `production_id`.
  static List<dynamic> productionDomain(int moId) => [
    '&',
    '|',
    ['raw_material_production_id', '=', moId],
    ['production_id', '=', moId],
    _scrapOnly,
  ];

  /// Reads one scrap move as a `stock.scrap`-shaped record, or null.
  Future<Map<String, dynamic>?> readOne(int id) async {
    final rows = await search([
      ['id', '=', id],
      _scrapOnly,
    ]);
    return rows.isEmpty ? null : rows.first;
  }

  /// Scrap moves matching [domain], as `stock.scrap`-shaped records.
  Future<List<Map<String, dynamic>>> search(
    List<dynamic> domain, {
    int? limit,
    int? offset,
  }) async {
    final response = await _call({
      'model': 'stock.move',
      'method': 'search_read',
      'args': [domain],
      'kwargs': {
        'fields': fields,
        'order': 'id desc',
        if (limit != null) 'limit': limit,
        if (offset != null) 'offset': offset,
      },
    });
    if (response is! List) return [];

    final moves = response.whereType<Map>().toList();
    final lotNames = await _lotNames(moves);
    return [for (final move in moves) normalize(move, lotNames)];
  }

  Future<int> count(List<dynamic> domain) async {
    final total = await _call({
      'model': 'stock.move',
      'method': 'search_count',
      'args': [domain],
      'kwargs': {},
    });
    return total is int ? total : 0;
  }

  /// `stock.lot` names for every lot on [moves] — `lot_ids` only carries ids.
  Future<Map<int, String>> _lotNames(List<Map> moves) async {
    final ids = <int>{
      for (final move in moves)
        if (move['lot_ids'] is List)
          ...(move['lot_ids'] as List).whereType<int>(),
    };
    if (ids.isEmpty) return const {};
    try {
      final rows = await _call({
        'model': 'stock.lot',
        'method': 'read',
        'args': [
          ids.toList(),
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

  /// Reshapes a scrap `stock.move` into the record `stock.scrap` used to return,
  /// so `ScrapItem`, the detail form and the MO's Scraps tab read it unchanged.
  static Map<String, dynamic> normalize(
    Map move, [
    Map<int, String> lotNames = const {},
  ]) {
    final lotIds = move['lot_ids'] is List
        ? (move['lot_ids'] as List).whereType<int>().toList()
        : <int>[];
    final state = move['state'];
    final reference = move['reference'];

    // Odoo sends `false` for an empty char / many2one; the screens expect a
    // string or null, and `reference` is empty until the scrap is validated.
    return {
      'id': move['id'],
      'name': reference is String && reference.isNotEmpty ? reference : 'New',
      'scrap_qty': move['quantity'],
      'state': state,
      // A scrap move is created with the current time as its scheduled date;
      // `stock.scrap.date_done` was only set once the scrap was done.
      'date_done': state == 'done' ? move['date'] : false,
      'product_id': move['product_id'],
      'production_id': _firstMany2one(
        move['production_id'],
        move['raw_material_production_id'],
      ),
      'origin': move['origin'],
      'company_id': move['company_id'],
      'should_replenish': move['should_replenish_scrapped'] == true,
      'tracking': move['has_tracking'] is String
          ? move['has_tracking']
          : 'none',
      'lot_id': lotIds.isEmpty
          ? false
          : [lotIds.first, lotIds.map((id) => lotNames[id] ?? '').join(', ')],
      'location_id': move['location_id'],
      'scrap_location_id': move['location_dest_id'],
    };
  }

  static dynamic _firstMany2one(dynamic a, dynamic b) =>
      a is List && a.isNotEmpty ? a : (b is List && b.isNotEmpty ? b : false);

  /// Translates values the screens write on a `stock.scrap` into `stock.move`
  /// ones. Keys with no renamed equivalent pass through untouched.
  static Map<String, dynamic> toMoveValues(Map<String, dynamic> scrap) {
    const renamed = {
      'scrap_qty': 'quantity',
      'date_done': 'date',
      'should_replenish': 'should_replenish_scrapped',
    };
    final values = <String, dynamic>{};
    scrap.forEach((key, value) {
      if (key == 'lot_id') {
        // many2one → many2many: set the one lot, or clear them all.
        values['lot_ids'] = value is int
            ? [
                [
                  6,
                  0,
                  [value],
                ],
              ]
            : [
                [5, 0, 0],
              ];
      } else {
        values[renamed[key] ?? key] = value;
      }
    });
    return values;
  }

  /// Creates the draft scrap move for a `stock.scrap`-shaped [scrap] map (what
  /// the MO form's scrap dialog builds) and returns its id.
  ///
  /// The source location follows `mrp.production.action_scrap`: components come
  /// out of the components location, a finished order's product out of the
  /// finished-products location.
  ///
  /// The destination is always sent: the company's scrap location. Leaving it
  /// to the move's compute is NOT safe once `production_id` is set — mrp's
  /// `_compute_location_dest_id` then fills the order's own destination and the
  /// source becomes the Production location, so the "scrap" would book stock
  /// *into* the warehouse (checked live on Odoo 20). The web form avoids this by
  /// passing `default_location_dest_id` in its context.
  Future<int?> create(Map<String, dynamic> scrap) async {
    final values = toMoveValues(scrap);
    values['is_scrap'] = true;

    final moId = scrap['production_id'];
    if (moId is int) {
      final orders = await _call({
        'model': 'mrp.production',
        'method': 'read',
        'args': [
          [moId],
          [
            'name',
            'state',
            'company_id',
            'location_src_id',
            'location_dest_id',
          ],
        ],
        'kwargs': {},
      });
      if (orders is List && orders.isNotEmpty && orders.first is Map) {
        final order = orders.first as Map;
        final location = _id(
          order['state'] == 'done'
              ? order['location_dest_id']
              : order['location_src_id'],
        );
        final company = _id(order['company_id']);
        if (location != null) values['location_id'] = location;
        if (company != null) values['company_id'] = company;
        // `stock.scrap` defaulted the source document to the order's name.
        values['origin'] = order['name'];
      }
    }

    final company = values['company_id'];
    final scrapLocation = await _scrapLocationId(
      company is int ? company : null,
    );
    if (scrapLocation != null) values['location_dest_id'] = scrapLocation;

    final created = await _call({
      'model': 'stock.move',
      'method': 'create',
      'args': [values],
      'kwargs': {},
    });
    if (created is int) return created;
    if (created is List && created.isNotEmpty && created.first is int) {
      return created.first as int;
    }
    return null;
  }

  /// The company's scrap location — `res.company.scrap_location_id` (what
  /// `mrp.production.action_scrap` passes as `default_location_dest_id`), or,
  /// failing that, an inventory-usage location of the company or a shared one
  /// (the compute behind that field).
  Future<int?> _scrapLocationId(int? companyId) async {
    if (companyId != null) {
      try {
        final companies = await _call({
          'model': 'res.company',
          'method': 'read',
          'args': [
            [companyId],
            ['scrap_location_id'],
          ],
          'kwargs': {},
        });
        if (companies is List &&
            companies.isNotEmpty &&
            companies.first is Map) {
          final id = _id((companies.first as Map)['scrap_location_id']);
          if (id != null) return id;
        }
      } catch (_) {
        // No access to the company: search the locations instead.
      }
    }

    try {
      final found = await _call({
        'model': 'stock.location',
        'method': 'search',
        'args': [
          [
            ['usage', '=', 'inventory'],
            if (companyId != null)
              [
                'company_id',
                'in',
                [companyId, false],
              ],
          ],
        ],
        'kwargs': {'limit': 1, 'order': 'id'},
      });
      if (found is List && found.isNotEmpty && found.first is int) {
        return found.first as int;
      }
    } catch (_) {
      // Null: the caller reports that no scrap location was found.
    }
    return null;
  }

  static int? _id(dynamic many2one) =>
      many2one is List && many2one.isNotEmpty && many2one.first is int
      ? many2one.first as int
      : null;

  /// *Confirm* on the scrap form (`stock.move.action_scrap`).
  ///
  /// Answers with a `stock.warn.insufficient.qty.scrap` action when the stock
  /// is short, otherwise with the ids of the scrapped move (Odoo turns a
  /// returned recordset into its id list) — never `True` as `stock.scrap` did.
  Future<ScrapResult> validate(int id, {String productName = ''}) async {
    try {
      final response = await _call({
        'model': 'stock.move',
        'method': 'action_scrap',
        'args': [
          [id],
        ],
        'kwargs': {},
      });

      if (response == true || response is List || response is int) {
        return const ScrapResult.success();
      }

      final warning = InsufficientScrapWarning.fromAction(
        response,
        scrapId: id,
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

  /// Accepts the insufficient-quantity wizard (`action_done`), which scraps the
  /// move regardless of stock. The wizard's link is `scrap_move_id` here, not
  /// `scrap_id`.
  Future<ScrapResult> confirm(InsufficientScrapWarning warning) async {
    try {
      final wizardId = await _call({
        'model': 'stock.warn.insufficient.qty.scrap',
        'method': 'create',
        'args': [
          {
            'scrap_move_id': warning.scrapId,
            if (warning.productId != null) 'product_id': warning.productId,
            if (warning.locationId != null) 'location_id': warning.locationId,
            'product_uom_name': warning.uomName,
            'quantity': warning.quantity,
          },
        ],
        'kwargs': {},
      });

      final id = wizardId is List && wizardId.isNotEmpty
          ? wizardId.first
          : wizardId;
      if (id is! int) {
        return const ScrapResult.failure('Could not confirm the scrap.');
      }

      await _call({
        'model': 'stock.warn.insufficient.qty.scrap',
        'method': 'action_done',
        'args': [
          [id],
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

  /// Drops the draft scrap move the user decided not to confirm — what the
  /// wizard's own Discard (`action_cancel`) does.
  Future<bool> discard(int id) async {
    try {
      await _call({
        'model': 'stock.move',
        'method': 'unlink',
        'args': [
          [id],
        ],
        'kwargs': {},
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Writes the edited scrap form back, [details] being `stock.scrap`-shaped.
  ///
  /// `production_id` needs care: mrp recomputes a move's source location from it
  /// (to the Production location) whenever it *changes*, which would turn the
  /// scrap into a stock increase. An unchanged value is therefore not sent, and
  /// a changed one is sent together with the move's current locations, which
  /// are then kept as given.
  Future<ScrapResult> update(int id, Map<String, dynamic> details) async {
    try {
      final values = toMoveValues(details);

      if (values.containsKey('production_id')) {
        final rows = await _call({
          'model': 'stock.move',
          'method': 'read',
          'args': [
            [id],
            [
              'production_id',
              'raw_material_production_id',
              'location_id',
              'location_dest_id',
            ],
          ],
          'kwargs': {},
        });
        if (rows is List && rows.isNotEmpty && rows.first is Map) {
          final current = rows.first as Map;
          final wanted = values['production_id'];
          final same =
              wanted == (_id(current['production_id']) ?? false) ||
              wanted == (_id(current['raw_material_production_id']) ?? false) ||
              (wanted == null &&
                  _id(current['production_id']) == null &&
                  _id(current['raw_material_production_id']) == null);
          if (same) {
            values.remove('production_id');
          } else {
            values.putIfAbsent(
              'location_id',
              () => _id(current['location_id']),
            );
            values.putIfAbsent(
              'location_dest_id',
              () => _id(current['location_dest_id']),
            );
          }
        }
      }

      await _call({
        'model': 'stock.move',
        'method': 'write',
        'args': [
          [id],
          values,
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
