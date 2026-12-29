import '../../../../core/company/session/company_session_manager.dart';
import '../../../../shared/models/odoo_wizard_action.dart';
import '../../../../shared/services/lot_service.dart';
import '../../../../shared/utils/odoo_error.dart';
import '../models/mo_lot_info.dart';
import '../models/produce_outcome.dart';

/// Sends one `call_kw` payload to Odoo and returns the decoded result.
typedef OdooCall = Future<dynamic> Function(Map<String, dynamic> payload);

/// Everything that finishes a manufacturing order and the lot/serial numbers it
/// needs on the way: *Mark as Done*, *Generate Serial/Lot*, picking a lot, and
/// answering the wizards Odoo raises in between.
///
/// ### Why this talks to Odoo the way it does
/// The web client does not compute lot names itself — it presses server
/// buttons. So does this service, which is what keeps behaviour identical on
/// 17, 18, 19 and 20:
/// • **Generate** is `mrp.production.action_generate_serial`. The server picks
///   the name (product sequence, then the next number after the product's last
///   lot — `_get_next_serial`, a private method no client can call), creates
///   the `stock.lot`, links it and sizes the quantities.
/// • **Mark as done** is `button_mark_done`. If a lot is missing, 17/18 fail
///   with *You need to supply a Lot/Serial Number for product…* (the fix is to
///   set one first, exactly as in the web form, not to hide the error), 19
///   generates it and stops, and 20 generates it and finishes.
/// • Wizards (backorder, consumption warning, serial numbers) are driven
///   through their own transient models with the context Odoo supplied.
///
/// Only the field name differs between versions: `lot_producing_id`
/// (many2one) up to 18, `lot_producing_ids` (many2many) from 19. 20 also lets
/// `button_mark_done` create the missing lot(s) itself instead of stopping.
class MoProductionService {
  final OdooCall _call;
  final Future<int> Function() _serverMajor;

  MoProductionService({OdooCall? call, Future<int> Function()? serverMajor})
    : _call =
          call ??
          ((payload) => CompanySessionManager.callKwWithCompany(payload)),
      _serverMajor = serverMajor ?? sessionMajor;

  /// Major version of the connected server (17, 18, 19…), 0 when unknown.
  Future<int> serverMajor() => _serverMajor();

  /// `stock.production.lot` was renamed `stock.lot` in Odoo 17.
  Future<String> _lotModel() async =>
      await _serverMajor() >= 17 ? 'stock.lot' : 'stock.production.lot';

  /// Major version of the signed-in server, from the stored session.
  static Future<int> sessionMajor() async {
    final session = await CompanySessionManager.getCurrentSession();
    final stored = session?.version;
    if (stored != null && stored > 0) return stored;
    final match = RegExp(r'\d+').firstMatch(session?.serverVersion ?? '');
    return match == null ? 0 : int.tryParse(match.group(0)!) ?? 0;
  }

  // ────────────────────────────────────────────────────────────────
  // Mark as done
  // ────────────────────────────────────────────────────────────────

  /// *Mark as Done* (`button_mark_done`).
  ///
  /// Returns [ProduceWizard] when Odoo needs an answer first (backorder?
  /// consumption warning? serial numbers?) and [ProduceFailed] with Odoo's own
  /// message when it refuses — the previous `response != null` check reported
  /// both of those as success.
  Future<ProduceOutcome> markDone(int moId) => _guard(
    () => _call({
      'model': 'mrp.production',
      'method': 'button_mark_done',
      'args': [
        [moId],
      ],
      'kwargs': {},
    }),
    failure: 'Failed to mark as done to manufacturing order',
  );

  /// The form's *Quantity* (`qty_producing`): how much of the order is
  /// being produced now. Less than the whole order, and *Produce* then asks
  /// whether to create a backorder for the rest.
  ///
  /// Written, then `set_qty_producing` replays the field's onchange so the
  /// component and by-product quantities follow — a plain write skips it.
  Future<ProduceOutcome> setQtyProducing(int moId, double quantity) async {
    try {
      await _call({
        'model': 'mrp.production',
        'method': 'write',
        'args': [
          [moId],
          {'qty_producing': quantity},
        ],
        'kwargs': {},
      });
      await _call({
        'model': 'mrp.production',
        'method': 'set_qty_producing',
        'args': [
          [moId],
        ],
        'kwargs': {},
      });
      return const ProduceDone();
    } catch (e) {
      return ProduceFailed(
        odooErrorMessage(e, fallback: 'Could not set the quantity to produce.'),
      );
    }
  }

  /// *Produce* with a quantity: [setQtyProducing], then `button_mark_done`.
  /// With less than the whole order, Odoo answers with its *Create a
  /// backorder?* wizard, handed back as [ProduceWizard] like every other.
  Future<ProduceOutcome> produceQuantity(int moId, double quantity) async {
    final set = await setQtyProducing(moId, quantity);
    if (set is ProduceFailed) return set;
    return markDone(moId);
  }

  // ────────────────────────────────────────────────────────────────
  // Lot / serial number
  // ────────────────────────────────────────────────────────────────

  /// The *Generate* button next to the Lot/Serial Number field.
  ///
  /// On 17/18 this creates a lot and fills the field (and, for serial tracking,
  /// sets the producing quantity to 1). On 19 it does the same for lots and for
  /// a single-unit serial order, and returns the *Assign Serial Numbers* wizard
  /// for a serial order of several units — surfaced as [ProduceWizard].
  Future<ProduceOutcome> generateSerial(int moId) => _guard(
    () => _call({
      'model': 'mrp.production',
      'method': 'action_generate_serial',
      'args': [
        [moId],
      ],
      'kwargs': {},
    }),
    failure: 'Could not generate a lot/serial number.',
  );

  /// Odoo 17's *Mass Produce* header button
  /// (`action_serial_mass_produce_wizard`).
  Future<ProduceOutcome> openSerialMassProduce(int moId) => _guard(
    () => _call({
      'model': 'mrp.production',
      'method': 'action_serial_mass_produce_wizard',
      'args': [
        [moId],
      ],
      'kwargs': {},
    }),
    failure: 'Mass produce is not available for this order right now.',
    requireWizard: true,
  );

  /// Sets [lotIds] as the lot(s) being produced.
  ///
  /// A plain `write` skips the form's onchange, so the one effect it has on
  /// serial orders is replayed here (`_onchange_producing` /
  /// `_change_producing`): the producing quantity follows the serial number(s).
  /// Lot-tracked orders skip it, as Odoo's own bypass does when only the lot
  /// changed.
  Future<ProduceOutcome> setProducingLots(
    MoLotInfo info,
    int moId,
    List<int> lotIds,
  ) async {
    try {
      await _call({
        'model': 'mrp.production',
        'method': 'write',
        'args': [
          [moId],
          {
            info.lotField: info.usesManyLots
                ? [
                    [6, 0, lotIds],
                  ]
                : (lotIds.isEmpty ? false : lotIds.first),
            if (info.usesManyLots && info.isSerial && lotIds.isNotEmpty)
              'qty_producing': lotIds.length,
          },
        ],
        'kwargs': {},
      });
    } catch (e) {
      return ProduceFailed(
        odooErrorMessage(e, fallback: 'Could not set the lot/serial number.'),
      );
    }

    if (info.isSerial && lotIds.isNotEmpty) {
      return _guard(
        () => _call({
          'model': 'mrp.production',
          'method': 'set_qty_producing',
          'args': [
            [moId],
          ],
          'kwargs': {},
        }),
        failure: 'The lot was set, but the quantities could not be updated.',
      );
    }
    return const ProduceDone();
  }

  /// Empties the field — the many2one's ✕ on 17/18, *Clear* on 19.
  ///
  /// 19's button is a server action that also resets the producing quantity and
  /// the component quantities that followed it
  /// (`action_clear_lot_producing_ids`), so it is pressed rather than imitated.
  Future<ProduceOutcome> clearProducingLots(MoLotInfo info, int moId) {
    if (!info.usesManyLots) return setProducingLots(info, moId, const []);
    return _guard(
      () => _call({
        'model': 'mrp.production',
        'method': 'action_clear_lot_producing_ids',
        'args': [
          [moId],
        ],
        'kwargs': {},
      }),
      failure: 'Could not clear the lot/serial number.',
    );
  }

  /// Uses the lot called [name] for the order, creating it when it does not
  /// exist yet — the many2one's *Create "…"* quick-create.
  Future<ProduceOutcome> useLotNamed(
    MoLotInfo info,
    int moId,
    String name,
  ) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      return const ProduceFailed('Enter a lot/serial number first.');
    }
    final productId = info.productId;
    if (productId == null) {
      return const ProduceFailed('This order has no product.');
    }

    final int lotId;
    try {
      lotId = await _findOrCreateLot(
        productId: productId,
        companyId: info.companyId,
        name: trimmed,
      );
    } catch (e) {
      return ProduceFailed(
        odooErrorMessage(
          e,
          fallback: 'Could not create the lot/serial number.',
        ),
      );
    }
    return setProducingLots(info, moId, [lotId]);
  }

  Future<int> _findOrCreateLot({
    required int productId,
    required int? companyId,
    required String name,
  }) async {
    final model = await _lotModel();

    final existing = await _call({
      'model': model,
      'method': 'search_read',
      'args': [
        [
          ['product_id', '=', productId],
          if (companyId != null) ...[
            '|',
            ['company_id', '=', false],
            ['company_id', '=', companyId],
          ],
          ['name', '=', name],
        ],
      ],
      'kwargs': {
        'fields': ['id'],
        'limit': 1,
      },
    });
    if (existing is List && existing.isNotEmpty && existing.first is Map) {
      final id = (existing.first as Map)['id'];
      if (id is int) return id;
    }

    final created = await _call({
      'model': model,
      'method': 'create',
      'args': [
        {
          'name': name,
          'product_id': productId,
          if (companyId != null) 'company_id': companyId,
        },
      ],
      'kwargs': {},
    });
    if (created is int) return created;
    if (created is List && created.isNotEmpty && created.first is int) {
      return created.first as int;
    }
    throw StateError('Odoo did not return the new lot id.');
  }

  /// Lot(s) currently set on the order, with names.
  ///
  /// 17/18 already carry the name (`[id, name]`); 19 only has ids and needs a
  /// read, which throws when it fails.
  Future<List<LotOption>> loadProducingLots(MoLotInfo info) async {
    if (!info.hasLots) return const [];
    final name = info.lotName;
    if (name != null && info.lotIds.length == 1) {
      return [LotOption(id: info.lotIds.first, name: name)];
    }

    final rows = await _call({
      'model': await _lotModel(),
      'method': 'read',
      'args': [
        info.lotIds,
        ['name'],
      ],
      'kwargs': {},
    });
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map(
          (row) => LotOption(
            id: row['id'] as int,
            name: (row['name'] ?? '').toString(),
          ),
        )
        .toList();
  }

  /// Lots that can be picked for this order — `domain="[('product_id', '=',
  /// product_id)]"` plus `check_company`. [query] is the typed search text.
  ///
  /// Throws when the lookup fails, so the picker can offer a retry instead of
  /// claiming the product has no lots. Results keep the server's `name` order,
  /// like the many2one dropdown.
  Future<List<LotOption>> searchLots(
    MoLotInfo info, {
    String query = '',
    int limit = 40,
  }) async {
    final productId = info.productId;
    if (productId == null) return const [];
    return LotService.searchLots(
      productId,
      companyId: info.companyId,
      query: query,
      limit: limit,
    );
  }

  // ────────────────────────────────────────────────────────────────
  // Wizards Odoo raises while finishing an order
  // ────────────────────────────────────────────────────────────────

  /// Presses [method] on [action]'s wizard.
  ///
  /// Odoo hands these wizards over as an action plus a context full of
  /// `default_*` values; the web client creates the transient record from them
  /// and clicks a button. Doing the same server-side keeps every rule (which
  /// orders get a backorder, which quantities are set) in Odoo.
  ///
  /// Used for:
  /// • `mrp.production.backorder` → `action_backorder` / `action_close_mo`
  /// • `mrp.consumption.warning` → `action_confirm` / `action_set_qty`
  Future<ProduceOutcome> runWizard(
    OdooWizardAction action,
    String method, {
    String failure = 'Could not complete the manufacturing order.',
  }) => _guard(() async {
    final id =
        action.resId ??
        await _call({
          'model': action.resModel,
          'method': 'create',
          'args': [<String, dynamic>{}],
          'kwargs': {'context': action.context},
        });
    return _call({
      'model': action.resModel,
      'method': method,
      'args': [
        [_firstId(id)],
      ],
      'kwargs': {'context': action.context},
    });
  }, failure: failure);

  /// Whether the signed-in user belongs to the group [xmlId]
  /// (`res.users.has_group`).
  ///
  /// Odoo 18 dropped the implicit current user from that method and wants the
  /// user id first, the same way [LotService.hasLotGroup] handles it.
  Future<bool> userHasGroup(String xmlId) async {
    try {
      final session = await CompanySessionManager.getCurrentSession();
      final userId = session?.userId;
      final major = await _serverMajor();
      final response = await _call({
        'model': 'res.users',
        'method': 'has_group',
        'args': major >= 18 && userId != null ? [userId, xmlId] : [xmlId],
        'kwargs': {},
      });
      return response == true;
    } catch (_) {
      return false;
    }
  }

  /// Display names of products, for wizards that only receive ids.
  Future<Map<int, String>> productNames(Iterable<int> ids) async {
    final unique = ids.toSet().toList();
    if (unique.isEmpty) return const {};
    try {
      final rows = await _call({
        'model': 'product.product',
        'method': 'read',
        'args': [
          unique,
          ['display_name'],
        ],
        'kwargs': {},
      });
      if (rows is! List) return const {};
      return {
        for (final row in rows.whereType<Map>())
          if (row['id'] is int)
            row['id'] as int: (row['display_name'] ?? '').toString(),
      };
    } catch (_) {
      return const {};
    }
  }

  // ────────────────────────────────────────────────────────────────
  // Shared plumbing
  // ────────────────────────────────────────────────────────────────

  /// Runs [body] and sorts what comes back into a [ProduceOutcome].
  ///
  /// [requireWizard] is for calls whose only purpose is to open a wizard: a
  /// plain `true`/`false` then means Odoo declined, not that it succeeded.
  Future<ProduceOutcome> _guard(
    Future<dynamic> Function() body, {
    required String failure,
    bool requireWizard = false,
  }) async {
    try {
      final result = await body();
      final wizard = OdooWizardAction.tryParse(result);
      if (wizard != null) return ProduceWizard(wizard);
      if (requireWizard) return ProduceFailed(failure);
      return ProduceDone(openOrderIds: ProduceDone.ordersToOpen(result));
    } catch (e) {
      return ProduceFailed(odooErrorMessage(e, fallback: failure));
    }
  }

  /// `create` answers with an id on current servers and a one-element list on
  /// older ones.
  static int _firstId(dynamic created) {
    if (created is int) return created;
    if (created is List && created.isNotEmpty && created.first is int) {
      return created.first as int;
    }
    throw StateError('Odoo did not return the wizard id.');
  }
}
