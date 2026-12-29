import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/component_lot.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/component_lot_service.dart';

/// Records every `call_kw` payload and answers from a table keyed by
/// `model.method`.
class _FakeOdoo {
  final calls = <Map<String, dynamic>>[];
  final handlers = <String, dynamic Function(Map<String, dynamic>)>{};

  Future<dynamic> call(Map<String, dynamic> payload) async {
    calls.add(payload);
    final key = '${payload['model']}.${payload['method']}';
    final handler = handlers[key];
    if (handler == null) throw StateError('Unexpected call: $key');
    return handler(payload);
  }

  void on(String key, dynamic Function(Map<String, dynamic>) handler) =>
      handlers[key] = handler;

  List<String> get methods => [
    for (final c in calls) '${c['model']}.${c['method']}',
  ];

  Map<String, dynamic> first(String key) =>
      calls.firstWhere((c) => '${c['model']}.${c['method']}' == key);

  Map<dynamic, dynamic> contextOf(Map<String, dynamic> call) =>
      (call['kwargs'] as Map)['context'] as Map;
}

StockMove move({
  String tracking = 'serial',
  double toConsume = 3,
  List<dynamic>? location = const [8, 'WH/Stock'],
  List<dynamic>? dest = const [15, 'Virtual/Production'],
}) => StockMove(
  id: 77,
  productId: const [12, '[D_0045_N] Stool (Navy)'],
  locationId: location,
  locationDestId: dest,
  toConsume: toConsume,
  quantity: 0,
  picked: false,
  hasTracking: tracking,
  companyId: const [1, 'My Company'],
);

void main() {
  late _FakeOdoo odoo;
  late ComponentLotService service;

  ComponentLotService serviceFor(int major) =>
      ComponentLotService(call: odoo.call, serverMajor: () async => major);

  setUp(() {
    odoo = _FakeOdoo();
    service = serviceFor(19);
  });

  /// `stock.move.read` answering the totals the flag check reads.
  void totals({required double planned, required double consumed}) => odoo.on(
    'stock.move.read',
    (_) => [
      {'id': 77, 'product_uom_qty': planned, 'quantity': consumed},
    ],
  );

  test(
    'popup context is what action_show_details passes for an MO component',
    () {
      expect(ComponentLotService.popupContext(46), {
        'force_manual_consumption': true,
        'active_mo_id': 46,
        'show_destination_location': false,
      });
    },
  );

  test('Odoo 20 renamed the popup flag to force_move_picked', () {
    // 20's `action_show_details` sets `force_move_picked`; `force_manual_consumption`
    // and `stock.move.manual_consumption` are gone.
    expect(ComponentLotService.popupContext(46, major: 20), {
      'force_move_picked': true,
      'active_mo_id': 46,
      'show_destination_location': false,
    });
    for (final major in [0, 17, 18, 19]) {
      expect(
        ComponentLotService.popupContext(46, major: major),
        ComponentLotService.popupContext(46),
        reason: '$major',
      );
    }
  });

  group('consumed-by-hand flag per Odoo version', () {
    setUp(() {
      odoo.on('stock.move.line.create', (_) => 31);
      odoo.on('stock.move.write', (_) => true);
      totals(planned: 3, consumed: 1);
    });

    const stock = ComponentStock(
      quantId: 900,
      lotId: 5,
      lotName: 'SN-0005',
      onHand: 1,
      available: 1,
    );

    test('17-19 write manual_consumption together with picked', () async {
      for (final major in [17, 18, 19]) {
        odoo.calls.clear();
        await serviceFor(major).addFromStock(move(), 46, stock);

        final write = odoo.first('stock.move.write');
        expect(write['args'], [
          [77],
          {'manual_consumption': true, 'picked': true},
        ], reason: '$major');
        expect(odoo.contextOf(write)['force_manual_consumption'], isTrue);
      }
    });

    test(
      '20 writes only picked: manual_consumption no longer exists',
      () async {
        await serviceFor(20).addFromStock(move(), 46, stock);

        final write = odoo.first('stock.move.write');
        expect(write['args'], [
          [77],
          {'picked': true},
        ]);
        final create = odoo.first('stock.move.line.create');
        for (final call in [create, write]) {
          final context = odoo.contextOf(call);
          expect(context['force_move_picked'], isTrue);
          expect(context.containsKey('force_manual_consumption'), isFalse);
        }
      },
    );
  });

  group('StockMove tracking fields', () {
    test('reads has_tracking, lots and the generate/import flags', () {
      final m = StockMove.fromJson({
        'id': 77,
        'product_id': [12, 'Stool'],
        'has_tracking': 'serial',
        'lot_ids': [5, 6],
        'display_assign_serial': true,
        'display_import_lot': false,
        'location_id': [8, 'WH/Stock'],
        'location_dest_id': [15, 'Prod'],
        'company_id': [1, 'Co'],
        'picked': false,
      });

      expect(m.isTracked, isTrue);
      expect(m.isSerialTracked, isTrue);
      expect(m.lotIds, [5, 6]);
      expect(m.canGenerateLots, isTrue);
      expect(m.canImportLots, isFalse);
      expect(m.productIdValue, 12);
      expect(m.locationIdValue, 8);
      expect(m.locationDestIdValue, 15);
      expect(m.companyIdValue, 1);
    });

    test('an untracked component, as Odoo sends it, is not tracked', () {
      final m = StockMove.fromJson({
        'id': 1,
        'has_tracking': 'none',
        'lot_ids': false,
        'picked': true,
      });
      expect(m.isTracked, isFalse);
      expect(m.lotIds, isEmpty);
    });

    test('an unset selection (false) is "none"', () {
      final m = StockMove.fromJson({'id': 1, 'has_tracking': false});
      expect(m.hasTracking, 'none');
      expect(m.isTracked, isFalse);
    });
  });

  group('loadLines', () {
    test('reads lot, location and quantity of every line', () async {
      odoo.on(
        'stock.move.line.search_read',
        (_) => [
          {
            'id': 1,
            'lot_id': [5, 'SN-0005'],
            'lot_name': false,
            'quantity': 1.0,
            'location_id': [8, 'WH/Stock'],
            'product_uom_id': [1, 'Units'],
          },
          {
            'id': 2,
            'lot_id': false,
            'lot_name': 'NEW-1',
            'quantity': 2,
            'location_id': [8, 'WH/Stock'],
            'product_uom_id': [1, 'Units'],
          },
          {
            'id': 3,
            'lot_id': false,
            'lot_name': false,
            'quantity': 1.0,
            'location_id': false,
            'product_uom_id': false,
          },
        ],
      );

      final lines = await service.loadLines(77);

      expect(lines.map((l) => l.lotName), ['SN-0005', 'NEW-1', '']);
      expect(lines.map((l) => l.lotId), [5, null, null]);
      expect(lines[0].locationName, 'WH/Stock');
      expect(lines[0].uomName, 'Units');
      expect(lines[1].quantity, 2);
      expect(lines[2].isMissingLot, isTrue);
      final domain =
          (odoo.first('stock.move.line.search_read')['args'] as List).first
              as List;
      expect(domain, [
        ['move_id', '=', 77],
      ]);
    });
  });

  group('searchStock', () {
    test(
      'asks for lots of the product in the source location, in stock',
      () async {
        odoo.on(
          'stock.quant.search_read',
          (_) => [
            {
              'id': 900,
              'lot_id': [5, 'SN-0005'],
              'location_id': [9, 'WH/Stock/Shelf 1'],
              'quantity': 1.0,
              'available_quantity': 1.0,
            },
            {
              'id': 901,
              'lot_id': [6, 'SN-0006'],
              'location_id': [9, 'WH/Stock/Shelf 1'],
              'quantity': 1.0,
              'available_quantity': 0.0,
            },
          ],
        );

        final stock = await service.searchStock(move());

        expect(stock.map((s) => s.lotName), ['SN-0005', 'SN-0006']);
        expect(stock[0].available, 1);
        expect(stock[1].available, 0, reason: 'reserved elsewhere');
        expect(stock[0].locationName, 'WH/Stock/Shelf 1');

        final call = odoo.first('stock.quant.search_read');
        final domain = (call['args'] as List).first as List;
        expect(domain, contains(equals(['product_id', '=', 12])));
        expect(domain, contains(equals(['location_id', 'child_of', 8])));
        expect(domain, contains(equals(['quantity', '>', 0])));
        expect(domain, contains(equals(['lot_id', '!=', false])));
        expect((call['kwargs'] as Map)['limit'], 40);
      },
    );

    test('a typed query narrows by lot name', () async {
      odoo.on('stock.quant.search_read', (_) => <dynamic>[]);

      await service.searchStock(move(), query: ' 0005 ');

      final domain =
          (odoo.first('stock.quant.search_read')['args'] as List).first as List;
      expect(domain, contains(equals(['lot_id.name', 'ilike', '0005'])));
    });

    test('a component with no product finds nothing', () async {
      final noProduct = StockMove(id: 1, picked: false);
      expect(await service.searchStock(noProduct), isEmpty);
      expect(odoo.calls, isEmpty);
    });
  });

  group('addFromStock', () {
    const stock = ComponentStock(
      quantId: 900,
      lotId: 5,
      lotName: 'SN-0005',
      onHand: 1,
      available: 1,
    );

    setUp(() => odoo.on('stock.move.line.create', (_) => 31));

    test(
      'creates a line from the quant, one unit for a serial number',
      () async {
        totals(planned: 3, consumed: 1);
        odoo.on('stock.move.write', (_) => true);

        await service.addFromStock(move(), 46, stock);

        final create = odoo.first('stock.move.line.create');
        expect(create['args'], [
          {'move_id': 77, 'product_id': 12, 'quant_id': 900, 'quantity': 1.0},
        ]);
        expect(odoo.contextOf(create), ComponentLotService.popupContext(46));
      },
    );

    test(
      'a lot leaves the quantity to the server unless one is given',
      () async {
        totals(planned: 3, consumed: 3);

        await service.addFromStock(move(tracking: 'lot'), 46, stock);
        expect(
          (odoo.first('stock.move.line.create')['args'] as List).first,
          isNot(contains('quantity')),
        );

        odoo.calls.clear();
        await service.addFromStock(
          move(tracking: 'lot'),
          46,
          stock,
          quantity: 2.5,
        );
        expect(
          ((odoo.first('stock.move.line.create')['args'] as List).first
              as Map)['quantity'],
          2.5,
        );
      },
    );

    test(
      'flags the component as consumed by hand when quantities differ',
      () async {
        totals(planned: 3, consumed: 1);
        odoo.on('stock.move.write', (_) => true);

        await service.addFromStock(move(), 46, stock);

        final write = odoo.first('stock.move.write');
        expect(write['args'], [
          [77],
          {'manual_consumption': true, 'picked': true},
        ]);
        expect(odoo.contextOf(write), ComponentLotService.popupContext(46));
      },
    );

    test('leaves it alone when the lots match the plan', () async {
      totals(planned: 3, consumed: 3);

      await service.addFromStock(move(), 46, stock);

      expect(odoo.methods, isNot(contains('stock.move.write')));
    });
  });

  group('setQuantity / removeLine', () {
    test('writes the new quantity with the popup context', () async {
      odoo.on('stock.move.line.write', (_) => true);
      totals(planned: 5, consumed: 4);
      odoo.on('stock.move.write', (_) => true);

      await service.setQuantity(move(tracking: 'lot'), 46, 31, 4);

      final write = odoo.first('stock.move.line.write');
      expect(write['args'], [
        [31],
        {'quantity': 4.0},
      ]);
      expect(odoo.contextOf(write), ComponentLotService.popupContext(46));
      expect(odoo.methods, contains('stock.move.write'));
    });

    test('unlinks the line', () async {
      odoo.on('stock.move.line.unlink', (_) => true);
      totals(planned: 3, consumed: 0);
      odoo.on('stock.move.write', (_) => true);

      await service.removeLine(move(), 46, 31);

      expect(odoo.first('stock.move.line.unlink')['args'], [
        [31],
      ]);
    });

    test('an Odoo refusal is thrown to the caller', () async {
      odoo.on('stock.move.line.write', (_) => throw StateError('refused'));

      expect(
        () => service.setQuantity(move(tracking: 'lot'), 46, 31, 4),
        throwsStateError,
      );
    });
  });

  group('generate / import', () {
    List<Map<String, dynamic>> returned(
      List<String> names, {
      String tracking = 'serial',
    }) => [
      for (final name in names)
        {
          // The server echoes the whole defaults dictionary...
          'move_id': 77,
          'tracking': tracking,
          'quantity': 1,
          'company_id': 1,
          'lot_name': name,
          // ...and many2one values as {id, display_name} for the web client.
          'product_id': {'id': 12, 'display_name': 'Stool'},
          'location_id': {'id': 8, 'display_name': 'WH/Stock'},
          'location_dest_id': {'id': 15, 'display_name': 'Prod'},
          'product_uom_id': {'id': 1, 'display_name': 'Units'},
        },
    ];

    test(
      'asks the server for a run of serial numbers, then adds the lines',
      () async {
        odoo.on(
          'stock.move.action_generate_lot_line_vals',
          (_) => returned(['SN001', 'SN002', 'SN003']),
        );
        odoo.on('stock.move.write', (_) => true);
        odoo.on('stock.move.line.search_read', (_) => <dynamic>[]);
        totals(planned: 3, consumed: 3);

        final added = await service.generate(
          move(),
          46,
          isImport: false,
          first: 'SN001',
          count: 3,
        );

        expect(added, 3);

        final generate = odoo.first('stock.move.action_generate_lot_line_vals');
        final args = generate['args'] as List;
        expect(args[0], {
          'default_move_id': 77,
          'default_product_id': 12,
          'default_location_id': 8,
          'default_location_dest_id': 15,
          'default_company_id': 1,
          'default_tracking': 'serial',
          'default_quantity': 3.0,
        });
        expect(args.sublist(1), ['generate', 'SN001', 3, '']);

        final write = odoo.calls.firstWhere(
          (c) => c['method'] == 'write' && c['model'] == 'stock.move',
        );
        final commands =
            ((write['args'] as List)[1] as Map)['move_line_ids'] as List;
        expect(commands, hasLength(3));
        final first = (commands.first as List)[2] as Map;
        expect((commands.first as List).sublist(0, 2), [0, 0]);
        expect(first, {
          'move_id': 77,
          'company_id': 1,
          'quantity': 1,
          'lot_name': 'SN001',
          // many2one values are plain ids again, related fields are dropped
          'product_id': 12,
          'location_id': 8,
          'location_dest_id': 15,
          'product_uom_id': 1,
        });
        expect(first, isNot(contains('tracking')));
        expect(odoo.contextOf(write), ComponentLotService.popupContext(46));
      },
    );

    test(
      'lot tracking sends the total to split and the quantity per lot',
      () async {
        odoo.on(
          'stock.move.action_generate_lot_line_vals',
          (_) => returned(['LOT001', 'LOT002'], tracking: 'lot'),
        );
        odoo.on('stock.move.write', (_) => true);
        odoo.on('stock.move.line.search_read', (_) => <dynamic>[]);
        totals(planned: 10, consumed: 10);

        await service.generate(
          move(tracking: 'lot', toConsume: 10),
          46,
          isImport: false,
          first: 'LOT001',
          count: 5,
          totalQuantity: 10,
        );

        final args =
            odoo.first('stock.move.action_generate_lot_line_vals')['args']
                as List;
        expect((args[0] as Map)['default_tracking'], 'lot');
        expect((args[0] as Map)['default_quantity'], 10);
        expect(args[3], 5, reason: 'quantity per lot');
      },
    );

    test('import passes the pasted text', () async {
      odoo.on(
        'stock.move.action_generate_lot_line_vals',
        (_) => returned(['A', 'B']),
      );
      odoo.on('stock.move.write', (_) => true);
      odoo.on('stock.move.line.search_read', (_) => <dynamic>[]);
      totals(planned: 2, consumed: 2);

      await service.generate(move(), 46, isImport: true, lotText: 'A\nB');

      final args =
          odoo.first('stock.move.action_generate_lot_line_vals')['args']
              as List;
      expect(args[1], 'import');
      expect(args[4], 'A\nB');
    });

    test('adds nothing when the server returns nothing', () async {
      odoo.on('stock.move.action_generate_lot_line_vals', (_) => <dynamic>[]);
      totals(planned: 3, consumed: 0);

      final added = await service.generate(
        move(),
        46,
        isImport: false,
        first: 'SN001',
        count: 1,
      );

      expect(added, 0);
      expect(odoo.methods, isNot(contains('stock.move.write')));
    });

    test('refuses a line that has no locations', () async {
      expect(
        () => service.generate(
          move(location: null),
          46,
          isImport: false,
          first: 'SN001',
          count: 1,
        ),
        throwsStateError,
      );
    });
  });

  group('Generate replaces the current lines, like Odoo', () {
    /// Existing lines: two still without a lot (what reserving a serial
    /// component from lot-less stock leaves) and one named.
    void existingLines() => odoo.on(
      'stock.move.line.search_read',
      (_) => [
        {'id': 1, 'lot_id': false, 'lot_name': false, 'quantity': 1.0},
        {'id': 2, 'lot_id': false, 'lot_name': false, 'quantity': 1.0},
        {
          'id': 3,
          'lot_id': [5, 'SN-0005'],
          'lot_name': false,
          'quantity': 1.0,
        },
      ],
    );

    List<Map<String, dynamic>> twoNames() => [
      for (final n in ['SN001', 'SN002'])
        {
          'move_id': 77,
          'lot_name': n,
          'quantity': 1,
          'product_id': {'id': 12, 'display_name': 'Stool'},
          'location_id': {'id': 8, 'display_name': 'WH/Stock'},
          'location_dest_id': {'id': 15, 'display_name': 'Prod'},
        },
    ];

    List<dynamic> writtenCommands() {
      final write = odoo.calls.firstWhere(
        (c) =>
            c['model'] == 'stock.move' &&
            c['method'] == 'write' &&
            ((c['args'] as List)[1] as Map).containsKey('move_line_ids'),
      );
      return ((write['args'] as List)[1] as Map)['move_line_ids'] as List;
    }

    setUp(() {
      existingLines();
      odoo.on('stock.move.action_generate_lot_line_vals', (_) => twoNames());
      odoo.on('stock.move.write', (_) => true);
      totals(planned: 2, consumed: 2);
    });

    test(
      'by default every existing line is deleted and the new ones created, in one write',
      () async {
        await service.generate(
          move(toConsume: 2),
          46,
          isImport: false,
          first: 'SN001',
          count: 2,
        );

        final commands = writtenCommands();
        expect(
          commands.map((c) => (c as List).first),
          [2, 2, 2, 0, 0],
          reason: 'three deletes, then two creates',
        );
        expect((commands.take(3)).map((c) => (c as List)[1]), [1, 2, 3]);
        // One write: nothing is deleted if the creates are refused.
        expect(
          odoo.calls.where(
            (c) =>
                c['model'] == 'stock.move' &&
                c['method'] == 'write' &&
                ((c['args'] as List)[1] as Map).containsKey('move_line_ids'),
          ),
          hasLength(1),
        );
      },
    );

    test(
      'pressing it twice leaves the same lines, not twice as many',
      () async {
        for (var i = 0; i < 2; i++) {
          odoo.calls.clear();
          await service.generate(
            move(toConsume: 2),
            46,
            isImport: false,
            first: 'SN001',
            count: 2,
          );
          expect(
            writtenCommands().where((c) => (c as List).first == 0),
            hasLength(2),
          );
        }
      },
    );

    test('Keep current lines adds to what is there', () async {
      await service.generate(
        move(toConsume: 2),
        46,
        isImport: false,
        first: 'SN001',
        count: 2,
        keepLines: true,
      );

      expect(writtenCommands().map((c) => (c as List).first), [0, 0]);
      expect(odoo.methods, isNot(contains('stock.move.line.search_read')));
    });

    test('nothing is deleted when the server generates nothing', () async {
      odoo.on('stock.move.action_generate_lot_line_vals', (_) => <dynamic>[]);

      final added = await service.generate(
        move(),
        46,
        isImport: false,
        first: 'SN001',
        count: 2,
      );

      expect(added, 0);
      expect(odoo.methods, isNot(contains('stock.move.write')));
    });

    test('importing replaces the lines too', () async {
      await service.generate(
        move(toConsume: 2),
        46,
        isImport: true,
        lotText: 'SN001\nSN002',
      );

      expect(writtenCommands().map((c) => (c as List).first), [2, 2, 2, 0, 0]);
    });
  });

  group(
    'the operation type of the move is sent so lots come back as lot_id',
    () {
      /// `stock.move.read` answering both the totals and the operation type.
      void readMove({dynamic pickingType = const [5, 'WH: Manufacturing']}) =>
          odoo.on(
            'stock.move.read',
            (_) => [
              {
                'id': 77,
                'product_uom_qty': 2.0,
                'quantity': 2.0,
                'picking_type_id': pickingType,
              },
            ],
          );

      /// What the server returns once it has been told to use existing lots:
      /// `lot_id` pairs and an emptied `lot_name`.
      setUp(() {
        odoo.on(
          'stock.move.action_generate_lot_line_vals',
          (_) => <dynamic>[
            for (final id in [31, 32])
              {
                'move_id': 77,
                'lot_id': {'id': id, 'display_name': 'SN0$id'},
                'lot_name': false,
                'quantity': 1,
                'product_id': {'id': 12, 'display_name': 'Stool'},
              },
          ],
        );
        odoo.on('stock.move.line.search_read', (_) => <dynamic>[]);
        odoo.on('stock.move.write', (_) => true);
      });

      Map contextSent() =>
          (odoo.first('stock.move.action_generate_lot_line_vals')['args']
                      as List)
                  .first
              as Map;

      test('default_picking_type_id is the id of the move own type on every '
          'version', () async {
        for (final major in [17, 18, 19, 20]) {
          odoo.calls.clear();
          readMove();

          await serviceFor(major).generate(
            move(toConsume: 2),
            46,
            isImport: false,
            first: 'SN031',
            count: 2,
          );

          expect(contextSent()['default_picking_type_id'], 5, reason: '$major');
        }
      });

      test('import asks the same way', () async {
        readMove();

        await service.generate(
          move(toConsume: 2),
          46,
          isImport: true,
          lotText: 'A\nB',
        );

        expect(contextSent()['default_picking_type_id'], 5);
      });

      test('the type is read once, before the lines are generated', () async {
        readMove();

        await service.generate(
          move(toConsume: 2),
          46,
          isImport: false,
          first: 'SN031',
          count: 2,
        );

        bool readsType(Map<String, dynamic> call) =>
            call['model'] == 'stock.move' &&
            call['method'] == 'read' &&
            ((call['args'] as List)[1] as List).contains('picking_type_id');
        expect(odoo.calls.where(readsType), hasLength(1));
        expect(
          odoo.calls.indexWhere(readsType),
          lessThan(
            odoo.methods.indexOf('stock.move.action_generate_lot_line_vals'),
          ),
        );
      });

      test('lines come back with lot_id and carry it into the write', () async {
        readMove();

        await service.generate(
          move(toConsume: 2),
          46,
          isImport: false,
          first: 'SN031',
          count: 2,
        );

        final write = odoo.calls.firstWhere(
          (c) =>
              c['model'] == 'stock.move' &&
              c['method'] == 'write' &&
              ((c['args'] as List)[1] as Map).containsKey('move_line_ids'),
        );
        final commands =
            ((write['args'] as List)[1] as Map)['move_line_ids'] as List;
        final lines = [for (final c in commands) (c as List)[2] as Map];
        expect([for (final l in lines) l['lot_id']], [31, 32]);
        expect(lines.first, isNot(contains('picking_type_id')));
      });

      test('a move without an operation type sends none', () async {
        readMove(pickingType: false);

        await service.generate(
          move(toConsume: 2),
          46,
          isImport: false,
          first: 'SN031',
          count: 2,
        );

        expect(contextSent(), isNot(contains('default_picking_type_id')));
      });

      test(
        'without a company none is sent either (the server indexes it)',
        () async {
          readMove();
          final noCompany = StockMove(
            id: 77,
            productId: const [12, 'Stool'],
            locationId: const [8, 'WH/Stock'],
            locationDestId: const [15, 'Prod'],
            toConsume: 2,
            picked: false,
            hasTracking: 'serial',
          );

          await service.generate(
            noCompany,
            46,
            isImport: false,
            first: 'SN031',
            count: 2,
          );

          expect(contextSent(), isNot(contains('default_picking_type_id')));
          expect(contextSent(), isNot(contains('default_company_id')));
        },
      );
    },
  );

  group('per Odoo version', () {
    setUp(() {
      odoo.on(
        'stock.move.action_generate_lot_line_vals',
        (_) => <dynamic>[
          {
            'move_id': 77,
            'lot_name': 'SN001',
            'quantity': 1,
            'product_id': {'id': 12, 'display_name': 'Stool'},
          },
        ],
      );
      odoo.on('stock.move.line.search_read', (_) => <dynamic>[]);
      odoo.on('stock.move.write', (_) => true);
      totals(planned: 1, consumed: 1);
    });

    test('17 asks for mode "serial" (its server rejects "generate")', () async {
      await serviceFor(17).generate(
        move(toConsume: 1),
        46,
        isImport: false,
        first: 'SN001',
        count: 1,
      );

      final args =
          odoo.first('stock.move.action_generate_lot_line_vals')['args']
              as List;
      expect(args[1], 'serial');
    });

    for (final major in [18, 19, 20]) {
      test('$major asks for mode "generate"', () async {
        await serviceFor(major).generate(
          move(toConsume: 1),
          46,
          isImport: false,
          first: 'SN001',
          count: 1,
        );

        final args =
            odoo.first('stock.move.action_generate_lot_line_vals')['args']
                as List;
        expect(args[1], 'generate');
      });
    }

    test('import is "import" on every version', () async {
      for (final major in [17, 18, 19, 20]) {
        odoo.calls.clear();
        await serviceFor(
          major,
        ).generate(move(toConsume: 1), 46, isImport: true, lotText: 'SN001');
        final args =
            odoo.first('stock.move.action_generate_lot_line_vals')['args']
                as List;
        expect(args[1], 'import', reason: '$major');
      }
    });

    test('17 cannot generate lots, only serial numbers', () async {
      expect(
        () => serviceFor(17).generate(
          move(tracking: 'lot', toConsume: 4),
          46,
          isImport: false,
          first: 'LOT1',
          count: 2,
          totalQuantity: 4,
        ),
        throwsStateError,
      );
    });

    test('20 reads lines with uom_id (product_uom_id was renamed)', () async {
      await serviceFor(20).loadLines(77);

      final fields =
          ((odoo.first('stock.move.line.search_read')['kwargs']
                  as Map)['fields'])
              as List;
      expect(fields, contains('uom_id'));
      expect(fields, isNot(contains('product_uom_id')));
    });

    test('17-19 still read product_uom_id', () async {
      for (final major in [17, 18, 19]) {
        odoo.calls.clear();
        await serviceFor(major).loadLines(77);
        final fields =
            ((odoo.first('stock.move.line.search_read')['kwargs']
                    as Map)['fields'])
                as List;
        expect(fields, contains('product_uom_id'), reason: '$major');
        expect(fields, isNot(contains('uom_id')), reason: '$major');
      }
    });

    test('20 lines carry uom_id through, 17-19 product_uom_id', () async {
      odoo.on(
        'stock.move.action_generate_lot_line_vals',
        (_) => <dynamic>[
          {
            'move_id': 77,
            'lot_name': 'SN001',
            'quantity': 1,
            'uom_id': {'id': 1, 'display_name': 'Units'},
            'product_uom_id': {'id': 1, 'display_name': 'Units'},
          },
        ],
      );

      await serviceFor(20).generate(
        move(toConsume: 1),
        46,
        isImport: false,
        first: 'SN001',
        count: 1,
      );

      final write = odoo.calls.firstWhere(
        (c) =>
            c['model'] == 'stock.move' &&
            c['method'] == 'write' &&
            ((c['args'] as List)[1] as Map).containsKey('move_line_ids'),
      );
      final line =
          ((((write['args'] as List)[1] as Map)['move_line_ids'] as List).last
                  as List)[2]
              as Map;
      expect(line['uom_id'], 1);
    });

    test('20 hands lot tracking the move\'s unit of measure', () async {
      final lot = StockMove(
        id: 77,
        productId: const [12, 'Resin'],
        locationId: const [8, 'WH/Stock'],
        locationDestId: const [15, 'Prod'],
        toConsume: 4,
        picked: false,
        hasTracking: 'lot',
        productUom: const [7, 'kg'],
      );

      await serviceFor(20).generate(
        lot,
        46,
        isImport: false,
        first: 'LOT1',
        count: 4,
        totalQuantity: 4,
      );

      final context =
          (odoo.first('stock.move.action_generate_lot_line_vals')['args']
                      as List)
                  .first
              as Map;
      expect(context['default_uom_id'], 7);
    });

    test('19 does not send a unit of measure default', () async {
      final lot = StockMove(
        id: 77,
        productId: const [12, 'Resin'],
        locationId: const [8, 'WH/Stock'],
        locationDestId: const [15, 'Prod'],
        toConsume: 4,
        picked: false,
        hasTracking: 'lot',
        productUom: const [7, 'kg'],
      );

      await serviceFor(19).generate(
        lot,
        46,
        isImport: false,
        first: 'LOT1',
        count: 4,
        totalQuantity: 4,
      );

      final context =
          (odoo.first('stock.move.action_generate_lot_line_vals')['args']
                      as List)
                  .first
              as Map;
      expect(context, isNot(contains('default_uom_id')));
    });

    test(
      'a move carries its unit under product_uom (17-19) or uom_id (20)',
      () {
        expect(
          StockMove.fromJson({
            'id': 1,
            'product_uom': [3, 'Units'],
            'picked': false,
          }).uomIdValue,
          3,
        );
        expect(
          StockMove.fromJson({
            'id': 1,
            'uom_id': [4, 'kg'],
            'picked': false,
          }).uomIdValue,
          4,
        );
      },
    );

    test('a line reads its unit under either name', () {
      expect(
        ComponentLotLine.fromJson({
          'id': 1,
          'uom_id': [4, 'kg'],
          'product_uom_id': false,
        }).uomName,
        'kg',
      );
      expect(
        ComponentLotLine.fromJson({
          'id': 1,
          'product_uom_id': [3, 'Units'],
        }).uomName,
        'Units',
      );
    });
  });

  group('first serial suggestion', () {
    test('20 previews the next number without using it', () async {
      odoo.on(
        'product.product.read',
        (_) => [
          {
            'id': 12,
            'lot_sequence_id': [4, 'Cabinet lots'],
          },
        ],
      );
      odoo.on(
        'ir.sequence.read',
        (_) => [
          {'id': 4, 'number_next': 12},
        ],
      );
      odoo.on('ir.sequence.get_next_char', (_) => 'CAB-0012');

      final first = await serviceFor(
        20,
      ).suggestFirstSerial(move(), consume: false);

      expect(first, 'CAB-0012');
      expect(odoo.first('ir.sequence.get_next_char')['args'], [
        [4],
        12,
      ]);
      expect(odoo.methods, isNot(contains('ir.sequence.next_by_id')));
    });

    test('19\'s New button takes the next number of the sequence', () async {
      odoo.on(
        'product.product.read',
        (_) => [
          {
            'id': 12,
            'lot_sequence_id': [4, 'Cabinet lots'],
          },
        ],
      );
      odoo.on('ir.sequence.next_by_id', (_) => 'CAB-0013');

      final next = await serviceFor(
        19,
      ).suggestFirstSerial(move(), consume: true);

      expect(next, 'CAB-0013');
      expect(odoo.first('ir.sequence.next_by_id')['args'], [
        [4],
      ]);
    });

    test('a product without a sequence has no suggestion', () async {
      odoo.on(
        'product.product.read',
        (_) => [
          {'id': 12, 'lot_sequence_id': false},
        ],
      );

      expect(await service.suggestFirstSerial(move(), consume: false), isNull);
    });

    test('a server without the field simply has none', () async {
      odoo.on('product.product.read', (_) => throw StateError('Invalid field'));

      expect(await service.suggestFirstSerial(move(), consume: true), isNull);
    });
  });
}
