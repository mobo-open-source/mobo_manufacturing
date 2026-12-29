import '../../../../core/company/session/company_session_manager.dart';
import '../models/component_lot.dart';
import '../models/stock_move.dart';
import 'mo_production_service.dart' show MoProductionService, OdooCall;

/// Quantities of a component move after a change, as the server now holds them.
class ComponentTotals {
  /// `product_uom_qty` — what the order plans to consume.
  final double toConsume;

  /// `quantity` — what the move lines add up to.
  final double consumed;

  const ComponentTotals({required this.toConsume, required this.consumed});
}

/// Lot/serial numbers of one component of a manufacturing order — what the web
/// client's **Details** button on a component line opens (*Components* popup).
///
/// Odoo does not store "the lot of a component" on the move. A tracked
/// component is consumed through its `stock.move.line`s, each naming a lot and a
/// quantity, and the move's `quantity` is their sum. That is why typing a
/// quantity straight onto a tracked component ends in *You need to supply a
/// Lot/Serial Number for product…*: the line it creates has no lot. This service
/// edits the lines instead, using the same server calls as the popup:
/// • **Add from stock** creates a line from a `stock.quant` (`quant_id` — the
///   *Pick From* column). The server copies the lot and location from the quant
///   and works out the quantity
/// • **Quantity** and **Remove** write/unlink the line
/// • **Generate / Import** use `action_generate_lot_line_vals`, the method behind
///   the popup's buttons, then add the lines it returns
///
/// All calls carry the popup's context (`force_manual_consumption`, or
/// `force_move_picked` on 20, …) so the move is flagged as consumed by hand,
/// exactly as when the popup is saved.
class ComponentLotService {
  final OdooCall _call;
  final Future<int> Function() _serverMajor;

  ComponentLotService({OdooCall? call, Future<int> Function()? serverMajor})
    : _call =
          call ??
          ((payload) => CompanySessionManager.callKwWithCompany(payload)),
      _serverMajor = serverMajor ?? MoProductionService.sessionMajor;

  /// Major version of the connected server (17, 18, 19, 20…), 0 when unknown.
  Future<int> serverMajor() => _serverMajor();

  /// What `stock.move.action_show_details` passes the popup for an MO component.
  ///
  /// Odoo 20 dropped `stock.move.manual_consumption` and renamed the flag to
  /// `force_move_picked`; [major] 0 (unknown) keeps the 17-19 key.
  static Map<String, dynamic> popupContext(int moId, {int major = 0}) => {
    if (major >= 20)
      'force_move_picked': true
    else
      'force_manual_consumption': true,
    'active_mo_id': moId,
    'show_destination_location': false,
  };

  /// [popupContext] for the connected server.
  Future<Map<String, dynamic>> _popupContext(int moId) async =>
      popupContext(moId, major: await _serverMajor());

  /// The lot/serial lines of component move [moveId].
  Future<List<ComponentLotLine>> loadLines(int moveId) async {
    // Odoo 20 renamed `stock.move.line.product_uom_id` to `uom_id`. Picked
    // from the detected server version, but [_serverMajor] can come back 0
    // (unresolved — e.g. a session cached before version tracking existed,
    // or a server string that didn't parse) before it's actually known which
    // name is right, so a failed read because the GUESSED field doesn't
    // exist retries once with the other name rather than surfacing Odoo's
    // raw "Invalid field" error to the user.
    final preferred = await _serverMajor() >= 20 ? 'uom_id' : 'product_uom_id';
    final fallback = preferred == 'uom_id' ? 'product_uom_id' : 'uom_id';

    Future<dynamic> search(String uomField) => _call({
      'model': 'stock.move.line',
      'method': 'search_read',
      'args': [
        [
          ['move_id', '=', moveId],
        ],
      ],
      'kwargs': {
        'fields': [
          'id',
          'lot_id',
          'lot_name',
          'quantity',
          'location_id',
          uomField,
        ],
        'order': 'id',
      },
    });

    dynamic rows;
    try {
      rows = await search(preferred);
    } catch (e) {
      if (!e.toString().contains(preferred)) rethrow;
      rows = await search(fallback);
    }
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map(ComponentLotLine.fromJson)
        .toList(growable: false);
  }

  /// Planned vs. consumed quantity of [moveId], re-read from the server.
  Future<ComponentTotals> loadTotals(int moveId) async {
    final rows = await _call({
      'model': 'stock.move',
      'method': 'read',
      'args': [
        [moveId],
        ['product_uom_qty', 'quantity'],
      ],
      'kwargs': {},
    });
    final row = rows is List && rows.isNotEmpty && rows.first is Map
        ? rows.first as Map
        : const {};
    double number(dynamic value) => value is num ? value.toDouble() : 0;
    return ComponentTotals(
      toConsume: number(row['product_uom_qty']),
      consumed: number(row['quantity']),
    );
  }

  /// Lots/serials of the component that are in stock in (a child of) the move's
  /// source location — the options of the *Pick From* column. [query]
  /// narrows by lot name like the field's search box.
  Future<List<ComponentStock>> searchStock(
    StockMove move, {
    String query = '',
    int limit = 40,
  }) async {
    final productId = move.productIdValue;
    if (productId == null) return const [];
    final locationId = move.locationIdValue;

    final rows = await _call({
      'model': 'stock.quant',
      'method': 'search_read',
      'args': [
        [
          ['product_id', '=', productId],
          if (locationId != null) ['location_id', 'child_of', locationId],
          ['quantity', '>', 0],
          // A tracked component is picked by lot; lot-less stock is of no use.
          ['lot_id', '!=', false],
          if (query.trim().isNotEmpty) ['lot_id.name', 'ilike', query.trim()],
        ],
      ],
      'kwargs': {
        'fields': [
          'id',
          'lot_id',
          'location_id',
          'quantity',
          'available_quantity',
        ],
        'order': 'lot_id, id',
        'limit': limit,
      },
    });
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map(ComponentStock.fromJson)
        .where((stock) => stock.lotId != 0)
        .toList(growable: false);
  }

  /// Takes [stock] for the component: a new line on [move] for that lot.
  ///
  /// The quantity is left to the server (the demand still missing, capped at
  /// what the quant has free) unless [quantity] is given; a serial number is
  /// always one unit.
  Future<void> addFromStock(
    StockMove move,
    int moId,
    ComponentStock stock, {
    double? quantity,
  }) async {
    final productId = move.productIdValue;
    if (productId == null) throw StateError('The component has no product.');

    await _call({
      'model': 'stock.move.line',
      'method': 'create',
      'args': [
        {
          'move_id': move.id,
          'product_id': productId,
          // The server copies lot, location, package and owner from the quant.
          'quant_id': stock.quantId,
          if (move.isSerialTracked)
            'quantity': 1.0
          else if (quantity != null)
            'quantity': quantity,
        },
      ],
      'kwargs': {'context': await _popupContext(moId)},
    });
    await _flagConsumedByHand(move.id, moId);
  }

  /// Changes how much line [lineId] consumes.
  Future<void> setQuantity(
    StockMove move,
    int moId,
    int lineId,
    double quantity,
  ) async {
    await _call({
      'model': 'stock.move.line',
      'method': 'write',
      'args': [
        [lineId],
        {'quantity': quantity},
      ],
      'kwargs': {'context': await _popupContext(moId)},
    });
    await _flagConsumedByHand(move.id, moId);
  }

  /// Drops line [lineId] from the component.
  Future<void> removeLine(StockMove move, int moId, int lineId) async {
    await _call({
      'model': 'stock.move.line',
      'method': 'unlink',
      'args': [
        [lineId],
      ],
      'kwargs': {'context': await _popupContext(moId)},
    });
    await _flagConsumedByHand(move.id, moId);
  }

  /// *Generate* (a run from [first]) or *Import* (the pasted [lotText]) new
  /// lot/serial lines for the component — the web client's *Generate
  /// Serials/Lots* and *Import Serials/Lots* windows.
  ///
  /// Both ask `stock.move.action_generate_lot_line_vals` (17, 18, 19 and 20;
  /// the method behind those windows) for the move-line values. Serial numbers
  /// come out one per line; for lot tracking [count] is the quantity per lot and
  /// [totalQuantity] the quantity to split into lots.
  ///
  /// **Existing lines are replaced** unless [keepLines] is set, exactly as in
  /// Odoo, whose *Keep current lines* checkbox is off by default. The old lines
  /// are deleted and the new ones created in a single write, so a refusal leaves
  /// the component as it was and pressing Generate twice never piles lines up
  /// (the reserved lines that still lack a lot — which is what a serial
  /// component often starts with — are replaced by the named ones).
  ///
  /// Two version differences are handled here:
  /// • the 17 server takes mode `'serial'` where 18+ take `'generate'`, and
  ///   only generates serial numbers
  /// • 20 renamed the unit-of-measure field to `uom_id`
  ///
  /// The move's operation type is sent too, so the server hands back `lot_id`s
  /// (creating the lots) rather than bare names that Mark as Done would refuse.
  ///
  /// Returns how many lines were added.
  Future<int> generate(
    StockMove move,
    int moId, {
    required bool isImport,
    String first = '',
    int count = 0,
    String lotText = '',
    double? totalQuantity,
    bool keepLines = false,
  }) async {
    final productId = move.productIdValue;
    final locationId = move.locationIdValue;
    final destId = move.locationDestIdValue;
    if (productId == null || locationId == null || destId == null) {
      throw StateError(
        'The component line is missing its product or locations.',
      );
    }

    final major = await _serverMajor();
    if (!isImport && major < 18 && move.isLotTracked) {
      throw StateError('This Odoo version can only generate serial numbers.');
    }
    final uomId = move.uomIdValue;
    // `action_generate_lot_line_vals` only swaps the typed names for `lot_id`s
    // (`_create_lot_ids_from_move_line_vals`) when the context names an
    // operation type that uses existing lots — an MO's always does. Without it
    // the lines carry `lot_name` alone, which Mark as Done refuses on 17 and 20
    // (`_set_quantities`: *You need to supply Lot/Serial Number for products and
    // 'consume' them*). The method indexes `default_company_id` directly when it
    // gets a picking type, so one is only sent together with the company. The
    // missing `stock.lot` records are created by that call, as for receipts.
    final pickingTypeId = move.companyIdValue == null
        ? null
        : await _pickingTypeId(move.id);

    final generated = await _call({
      'model': 'stock.move',
      'method': 'action_generate_lot_line_vals',
      'args': [
        {
          // Same defaults the popup form's context carries.
          'default_move_id': move.id,
          'default_product_id': productId,
          'default_location_id': locationId,
          'default_location_dest_id': destId,
          if (move.companyIdValue != null)
            'default_company_id': move.companyIdValue,
          'default_tracking': move.hasTracking,
          'default_quantity': totalQuantity ?? move.toConsume ?? 0,
          if (pickingTypeId != null) 'default_picking_type_id': pickingTypeId,
          // 20 stamps lines of a lot with the move's unit, not the product's.
          if (major >= 20 && move.isLotTracked && uomId != null)
            'default_uom_id': uomId,
        },
        isImport ? 'import' : (major >= 18 ? 'generate' : 'serial'),
        first,
        count,
        lotText,
      ],
      'kwargs': {},
    });
    if (generated is! List || generated.isEmpty) return 0;

    final lines = [
      for (final values in generated.whereType<Map>())
        _moveLineValues(values, move.id),
    ];
    final replaced = keepLines
        ? const <int>[]
        : [for (final line in await loadLines(move.id)) line.id];

    await _call({
      'model': 'stock.move',
      'method': 'write',
      'args': [
        [move.id],
        {
          'move_line_ids': [
            // `Command.delete` first, then `Command.create`, in one save.
            for (final id in replaced) [2, id],
            for (final line in lines) [0, 0, line],
          ],
        },
      ],
      'kwargs': {'context': await _popupContext(moId)},
    });
    await _flagConsumedByHand(move.id, moId);
    return lines.length;
  }

  /// `picking_type_id` of [moveId] (a Many2one on `stock.move` in 17-20), or
  /// null when the move has none.
  Future<int?> _pickingTypeId(int moveId) async {
    final rows = await _call({
      'model': 'stock.move',
      'method': 'read',
      'args': [
        [moveId],
        ['picking_type_id'],
      ],
      'kwargs': {},
    });
    final row = rows is List && rows.isNotEmpty && rows.first is Map
        ? rows.first as Map
        : const {};
    final type = row['picking_type_id'];
    return type is List && type.isNotEmpty && type.first is int
        ? type.first as int
        : null;
  }

  /// The first serial/lot number Odoo suggests from the product's own sequence
  /// (`lot_sequence_id`), or null when the product has none or the server has no
  /// such feature.
  ///
  /// • [consume] false — a preview that does not advance the sequence. Odoo 20
  ///   fills the *First Serial Number* box with it when the Generate window
  ///   opens (`get_next_char`)
  /// • [consume] true — Odoo 19's **New** button (`next_by_id`), which takes the
  ///   next number; the server then recognises it when the lines are generated
  ///   and keeps the sequence consistent
  Future<String?> suggestFirstSerial(
    StockMove move, {
    required bool consume,
  }) async {
    final productId = move.productIdValue;
    if (productId == null) return null;
    try {
      final products = await _call({
        'model': 'product.product',
        'method': 'read',
        'args': [
          [productId],
          ['lot_sequence_id'],
        ],
        'kwargs': {},
      });
      final sequence = products is List && products.isNotEmpty
          ? (products.first as Map)['lot_sequence_id']
          : null;
      if (sequence is! List || sequence.isEmpty) return null;
      final sequenceId = sequence.first as int;

      if (consume) {
        final next = await _call({
          'model': 'ir.sequence',
          'method': 'next_by_id',
          'args': [
            [sequenceId],
          ],
          'kwargs': {},
        });
        return next is String && next.isNotEmpty ? next : null;
      }

      final rows = await _call({
        'model': 'ir.sequence',
        'method': 'read',
        'args': [
          [sequenceId],
          ['number_next'],
        ],
        'kwargs': {},
      });
      final numberNext = rows is List && rows.isNotEmpty
          ? (rows.first as Map)['number_next']
          : null;
      if (numberNext is! int) return null;
      final next = await _call({
        'model': 'ir.sequence',
        'method': 'get_next_char',
        'args': [
          [sequenceId],
          numberNext,
        ],
        'kwargs': {},
      });
      return next is String && next.isNotEmpty ? next : null;
    } catch (_) {
      // A suggestion is a convenience; older servers simply have no sequence.
      return null;
    }
  }

  /// Keeps only what a move line is created from. The method returns the whole
  /// defaults dictionary (including related read-only fields such as
  /// `tracking`) and many2one values as `{id, display_name}` for the web client.
  static Map<String, dynamic> _moveLineValues(Map values, int moveId) {
    const allowed = {
      'product_id',
      'location_id',
      'location_dest_id',
      'company_id',
      'lot_id',
      'lot_name',
      'quantity',
      'product_uom_id', // 17-19
      'uom_id', // 20
    };
    final out = <String, dynamic>{'move_id': moveId};
    for (final entry in values.entries) {
      final key = entry.key.toString();
      if (!allowed.contains(key)) continue;
      final value = entry.value;
      out[key] = value is Map ? value['id'] : value;
    }
    return out;
  }

  /// What the popup does when it is saved with a quantity that differs from the
  /// plan (`stock.move.write` with `force_manual_consumption`): the component is
  /// flagged as consumed by hand and picked, so *Produce All* keeps the lots
  /// chosen here instead of recomputing the consumption.
  ///
  /// Odoo 20 removed `stock.move.manual_consumption` (a move that is picked is
  /// now left alone by `_set_qty_producing`), so only `picked` is written there;
  /// naming the missing field would make `write` reject the whole payload.
  Future<void> _flagConsumedByHand(int moveId, int moId) async {
    final totals = await loadTotals(moveId);
    if ((totals.consumed - totals.toConsume).abs() < 1e-9) return;
    final major = await _serverMajor();
    final context = await _popupContext(moId);

    Future<void> write(bool includeManualConsumption) => _call({
      'model': 'stock.move',
      'method': 'write',
      'args': [
        [moveId],
        {
          if (includeManualConsumption) 'manual_consumption': true,
          'picked': true,
        },
      ],
      'kwargs': {'context': context},
    });

    // Same self-healing as `loadLines`: [_serverMajor] can be 0 (unresolved)
    // or simply wrong for this server, so a write rejected specifically for
    // naming this field retries once without it, rather than surfacing
    // Odoo's raw "Invalid field" error to the user.
    try {
      await write(major < 20);
    } catch (e) {
      if (major < 20 && e.toString().contains('manual_consumption')) {
        await write(false);
      } else {
        rethrow;
      }
    }
  }
}
