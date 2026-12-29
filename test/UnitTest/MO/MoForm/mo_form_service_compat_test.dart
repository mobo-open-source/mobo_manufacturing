import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/unbuild_outcome.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/status_chip.dart';
import 'package:mobo_manufacturing_app/shared/models/scrap_result.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  Map<String, dynamic> first(String key) =>
      calls.firstWhere((c) => '${c['model']}.${c['method']}' == key);

  List<String> get methods => [
    for (final c in calls) '${c['model']}.${c['method']}',
  ];
}

/// A `search_read` row of a finished `mrp.production`.
Map<String, dynamic> finishedMo(Map<String, dynamic> lot) => {
  'id': 9,
  'product_id': [12, 'Stool'],
  'product_qty': 2.0,
  'state': 'done',
  ...lot,
};

void main() {
  late _FakeOdoo odoo;

  /// The fields this audit found to differ: `stock.move.is_scrap` and
  /// `mrp.unbuild.lot_ids` exist only on Odoo 20.
  MoFormService serviceFor(int major) => MoFormService(
    call: odoo.call,
    serverMajor: () async => major,
    hasField: (model, field) async =>
        major >= 20 &&
        {
          'stock.move.is_scrap',
          'mrp.unbuild.lot_ids',
        }.contains('$model.$field'),
  );

  setUp(() {
    odoo = _FakeOdoo();
    SharedPreferences.setMockInitialValues({});
  });

  group('Unbuild', () {
    // `lot_id` (many2one) is `lot_ids` (many2many) on 20: the MO's own
    // `button_unbuild` defaults `default_lot_ids` to `lot_producing_ids`.
    Map<String, dynamic> unbuildValues() =>
        (odoo.first('mrp.unbuild.create')['args'] as List).first;

    test('Odoo 19 sends lot_id from lot_producing_ids', () async {
      odoo.on('mrp.unbuild.create', (_) => 5);
      odoo.on('mrp.unbuild.action_validate', (_) => true);

      final ok = await serviceFor(19).unbuildMo([
        finishedMo({
          'lot_producing_ids': [31, 32],
        }),
      ]);

      expect(ok, isA<UnbuildDone>());
      expect(unbuildValues(), {
        'mo_id': 9,
        'product_id': 12,
        'product_qty': 2.0,
        'lot_id': 31,
      });
    });

    test('Odoo 18 sends lot_id from the lot_producing_id pair', () async {
      odoo.on('mrp.unbuild.create', (_) => 5);
      odoo.on('mrp.unbuild.action_validate', (_) => true);

      await serviceFor(18).unbuildMo([
        finishedMo({
          'lot_producing_id': [31, 'LOT-31'],
        }),
      ]);

      expect(unbuildValues()['lot_id'], 31);
      expect(unbuildValues(), isNot(contains('lot_ids')));
    });

    test('Odoo 20 sends every produced lot as lot_ids', () async {
      odoo.on('mrp.unbuild.create', (_) => 5);
      odoo.on('mrp.unbuild.action_validate', (_) => true);

      final ok = await serviceFor(20).unbuildMo([
        finishedMo({
          'lot_producing_ids': [31, 32],
        }),
      ]);

      expect(ok, isA<UnbuildDone>());
      expect(unbuildValues()['lot_ids'], [
        [
          6,
          0,
          [31, 32],
        ],
      ]);
      // `mrp.unbuild.lot_id` no longer exists: sending it fails the create.
      expect(unbuildValues(), isNot(contains('lot_id')));
    });

    test('Odoo 20 with no lot sends an empty lot_ids set', () async {
      odoo.on('mrp.unbuild.create', (_) => 5);
      odoo.on('mrp.unbuild.action_validate', (_) => true);

      await serviceFor(20).unbuildMo([
        finishedMo({'lot_producing_ids': <int>[]}),
      ]);

      expect(unbuildValues()['lot_ids'], [
        [6, 0, <int>[]],
      ]);
    });

    test('an insufficient quantity is a question, not a failure', () async {
      // `action_validate` returns this wizard instead of True on 17-20 when the
      // finished product is not in stock — always for a product that is not
      // tracked in inventory. The app used to drop the draft and report
      // "Failed to unbuild manufacturing order".
      odoo.on('mrp.unbuild.create', (_) => 5);
      odoo.on(
        'mrp.unbuild.action_validate',
        (_) => {
          'name': 'Bacon Burger: Insufficient Quantity To Unbuild',
          'res_model': 'stock.warn.insufficient.qty.unbuild',
          'context': {
            'default_unbuild_id': 5,
            'default_quantity': 1.0,
            'default_product_uom_name': 'Units',
          },
        },
      );

      final outcome = await serviceFor(18).unbuildMo([
        finishedMo({
          'location_dest_id': [8, 'WH/Stock'],
        }),
      ]);

      expect(outcome, isA<UnbuildNeedsConfirmation>());
      final question = outcome as UnbuildNeedsConfirmation;
      expect(question.unbuildId, 5);
      expect(question.quantity, 1.0);
      expect(question.message, contains('1.00 Units from location WH/Stock'));
      // The draft stays until the user answers.
      expect(odoo.methods, isNot(contains('mrp.unbuild.unlink')));
    });

    test("a server error comes back with Odoo's message", () async {
      odoo.on(
        'mrp.unbuild.create',
        (_) =>
            throw Exception('You cannot unbuild a undone manufacturing order.'),
      );
      final outcome = await serviceFor(19).unbuildMo([finishedMo({})]);
      expect(outcome, isA<UnbuildFailed>());
      expect(
        (outcome as UnbuildFailed).message,
        contains('You cannot unbuild a undone manufacturing order.'),
      );
    });

    test('gives what the Unbuild button of the order defaults', () async {
      odoo.on('mrp.unbuild.create', (_) => 5);
      odoo.on('mrp.unbuild.action_validate', (_) => true);

      await serviceFor(18).unbuildMo([
        finishedMo({
          'qty_produced': 1.0,
          'company_id': [1, 'My Company'],
          'location_src_id': [8, 'WH/Stock'],
          'location_dest_id': [9, 'WH/Finished'],
        }),
      ]);

      // Out of where the order put the product, back where it took the
      // components from; the quantity the order produced, not the planned 2.
      expect(unbuildValues()['product_qty'], 1.0);
      expect(unbuildValues()['company_id'], 1);
      expect(unbuildValues()['location_id'], 9);
      expect(unbuildValues()['location_dest_id'], 8);
    });

    test('unbuilds the quantity asked for', () async {
      odoo.on('mrp.unbuild.create', (_) => 5);
      odoo.on('mrp.unbuild.action_validate', (_) => true);

      await serviceFor(18).unbuildMo([finishedMo({})], quantity: 0.5);

      expect(unbuildValues()['product_qty'], 0.5);
    });

    test('Confirm unbuilds the draft; Discard deletes it', () async {
      odoo.on('mrp.unbuild.action_unbuild', (_) => true);
      odoo.on('mrp.unbuild.unlink', (_) => true);

      expect(await serviceFor(18).confirmUnbuild(5), isA<UnbuildDone>());
      expect(odoo.first('mrp.unbuild.action_unbuild')['args'], [
        [5],
      ]);

      expect(await serviceFor(18).discardUnbuild(5), isTrue);
      expect(odoo.first('mrp.unbuild.unlink')['args'], [
        [5],
      ]);
    });

    test('a refused Confirm reports why and drops the draft', () async {
      odoo.on(
        'mrp.unbuild.action_unbuild',
        (_) => throw Exception(
          'You should provide a lot number for the final product.',
        ),
      );
      odoo.on('mrp.unbuild.unlink', (_) => true);

      final outcome = await serviceFor(18).confirmUnbuild(5);

      expect(outcome, isA<UnbuildFailed>());
      expect(odoo.methods, contains('mrp.unbuild.unlink'));
    });

    test('a serial number unbuilds one unit by default', () {
      expect(
        MoFormService.defaultUnbuildQuantity({
          'product_tracking': 'serial',
          'qty_produced': 3.0,
        }),
        1,
      );
      expect(
        MoFormService.defaultUnbuildQuantity({
          'product_tracking': 'none',
          'qty_produced': 3.0,
          'product_qty': 5.0,
        }),
        3.0,
      );
    });
  });

  group('Block a work order', () {
    test(
      'creates the loss line for the work center only, then blocks it',
      () async {
        // With `workorder_id` on the line, `button_block`
        // (`workcenter_id.order_ids.end_all()`) closes the line just created, the
        // work center is never blocked and `button_unblock` then fails. Odoo's
        // own Block wizard creates {loss_id, description, workcenter_id}.
        odoo.on('mrp.workcenter.productivity.create', (_) => 41);
        odoo.on('mrp.workcenter.productivity.button_block', (_) => null);

        for (final major in [17, 18, 19, 20]) {
          odoo.calls.clear();
          final ok = await serviceFor(major).blockWorkOrder(9, 10, 3, 5, 'jam');

          expect(ok, isTrue);
          final values =
              (odoo.first('mrp.workcenter.productivity.create')['args'] as List)
                  .first;
          expect(values, {
            'loss_id': 5,
            'description': 'jam',
            'workcenter_id': 3,
          });
          expect(values, isNot(contains('workorder_id')));
          expect(values, isNot(contains('production_id')));
          expect(
            odoo.first('mrp.workcenter.productivity.button_block')['args'],
            [
              [41],
            ],
          );
        }
      },
    );

    test('a server error reaches the caller', () async {
      odoo.on(
        'mrp.workcenter.productivity.create',
        (_) => throw Exception('x'),
      );
      await expectLater(
        serviceFor(19).blockWorkOrder(9, 10, 3, 5, 'jam'),
        throwsException,
      );
    });
  });

  group('Unbuild orders list', () {
    test('Odoo 20 gets a lot_id pair built from lot_ids', () async {
      odoo.on(
        'mrp.unbuild.search_read',
        (_) => [
          {
            'id': 1,
            'name': 'UB/1',
            'lot_ids': [31, 32],
          },
          {'id': 2, 'name': 'UB/2', 'lot_ids': <int>[]},
        ],
      );
      odoo.on(
        'stock.lot.read',
        (_) => [
          {'id': 31, 'name': 'LOT-31'},
          {'id': 32, 'name': 'LOT-32'},
        ],
      );

      final rows = await serviceFor(20).loadUnbuildOrders(9);

      expect((rows[0] as Map)['lot_id'], [31, 'LOT-31, LOT-32']);
      expect((rows[1] as Map)['lot_id'], false);
    });

    test('Odoo 19 rows are left exactly as Odoo sent them', () async {
      final raw = [
        {
          'id': 1,
          'lot_id': [31, 'LOT-31'],
        },
      ];
      odoo.on('mrp.unbuild.search_read', (_) => raw);

      final rows = await serviceFor(19).loadUnbuildOrders(9);

      expect(rows, raw);
      expect(odoo.methods, ['mrp.unbuild.search_read']);
    });
  });

  group('Scraps of an order', () {
    test('Odoo 19 reads stock.scrap by production_id', () async {
      odoo.on('stock.scrap.search_read', (_) => []);
      await serviceFor(19).loadStockScrap(9);
      final call = odoo.first('stock.scrap.search_read');
      expect((call['args'] as List).first, [
        ['production_id', '=', 9],
      ]);
    });

    test('Odoo 20 reads scrap moves of the order, in the old shape', () async {
      odoo.on(
        'stock.move.search_read',
        (_) => [
          {
            'id': 7,
            'reference': 'SP/00007',
            'quantity': 2.0,
            'state': 'done',
            'product_id': [12, 'Stool'],
            'date': '2026-05-01 10:00:00',
            'production_id': false,
            'raw_material_production_id': [9, 'MO/0001'],
            'company_id': [1, 'My Company'],
            'has_tracking': 'none',
            'lot_ids': <int>[],
          },
        ],
      );

      final rows = await serviceFor(20).loadStockScrap(9);

      expect(odoo.methods, ['stock.move.search_read']);
      final domain =
          (odoo.first('stock.move.search_read')['args'] as List).first;
      expect(domain, [
        '&',
        '|',
        ['raw_material_production_id', '=', 9],
        ['production_id', '=', 9],
        ['is_scrap', '=', true],
      ]);
      final row = rows.single as Map;
      // The keys ScrapPage reads.
      expect(row['name'], 'SP/00007');
      expect(row['scrap_qty'], 2.0);
      expect(row['date_done'], '2026-05-01 10:00:00');
      expect(row['product_id'], [12, 'Stool']);
      expect(row['lot_id'], false);
      expect(row['company_id'], [1, 'My Company']);
      expect(row['state'], 'done');
    });
  });

  group('Scrap from the MO form', () {
    final dialogValues = {
      'product_id': 12,
      'scrap_qty': 2.0,
      'should_replenish': true,
      'production_id': 9,
      'lot_id': 4,
    };

    test('Odoo 19 creates a stock.scrap and validates it', () async {
      odoo.on('stock.scrap.create', (_) => 3);
      odoo.on('stock.scrap.action_validate', (_) => true);

      final result = await serviceFor(19).scrapMo(dialogValues);

      expect(result.success, isTrue);
      expect((odoo.first('stock.scrap.create')['args'] as List).first, {
        'product_id': 12,
        'scrap_qty': 2.0,
        'should_replenish': true,
        'production_id': 9,
        'lot_id': 4,
      });
    });

    test(
      'Odoo 20 creates an is_scrap stock.move and calls action_scrap',
      () async {
        odoo.on(
          'mrp.production.read',
          (_) => [
            {
              'id': 9,
              'name': 'MO/0001',
              'state': 'progress',
              'company_id': [1, 'My Company'],
              'location_src_id': [8, 'WH/Stock'],
              'location_dest_id': [11, 'WH/Output'],
            },
          ],
        );
        odoo.on(
          'res.company.read',
          (_) => [
            {
              'id': 1,
              'scrap_location_id': [11, 'Scrap'],
            },
          ],
        );
        odoo.on('stock.move.create', (_) => 77);
        odoo.on('stock.move.action_scrap', (_) => [77]);

        final result = await serviceFor(20).scrapMo(dialogValues);

        expect(result.success, isTrue);
        expect(odoo.methods, [
          'mrp.production.read',
          'res.company.read',
          'stock.move.create',
          'stock.move.action_scrap',
        ]);
        final values = (odoo.first('stock.move.create')['args'] as List).first;
        expect(values['is_scrap'], isTrue);
        expect(values['quantity'], 2.0);
        expect(values['location_dest_id'], 11);
        expect(values['should_replenish_scrapped'], isTrue);
        expect(values['lot_ids'], [
          [
            6,
            0,
            [4],
          ],
        ]);
        expect(values, isNot(contains('scrap_qty')));
        expect(odoo.first('stock.move.action_scrap')['args'], [
          [77],
        ]);
      },
    );

    test('Odoo 20 hands back the insufficient-quantity warning', () async {
      odoo.on(
        'mrp.production.read',
        (_) => [
          {
            'id': 9,
            'name': 'MO/0001',
            'state': 'progress',
            'company_id': [1, 'My Company'],
            'location_src_id': [8, 'WH/Stock'],
            'location_dest_id': [11, 'WH/Output'],
          },
        ],
      );
      odoo.on(
        'res.company.read',
        (_) => [
          {
            'id': 1,
            'scrap_location_id': [11, 'Scrap'],
          },
        ],
      );
      odoo.on('stock.move.create', (_) => 77);
      odoo.on(
        'stock.move.action_scrap',
        (_) => {
          'res_model': 'stock.warn.insufficient.qty.scrap',
          'context': {
            'default_scrap_move_id': 77,
            'default_product_id': 12,
            'default_quantity': 2.0,
            'default_product_uom_name': 'Units',
          },
        },
      );

      final result = await serviceFor(20).scrapMo(dialogValues);

      expect(result.warning, isNotNull);
      expect(result.warning!.scrapId, 77);
    });

    test('Odoo 20 confirm and discard act on the move', () async {
      odoo.on('stock.warn.insufficient.qty.scrap.create', (_) => 31);
      odoo.on('stock.warn.insufficient.qty.scrap.action_done', (_) => [77]);
      odoo.on('stock.move.unlink', (_) => true);

      const warning = InsufficientScrapWarning(
        scrapId: 77,
        productId: 12,
        quantity: 2,
        uomName: 'Units',
      );
      final service = serviceFor(20);

      expect((await service.confirmInsufficientScrap(warning)).success, isTrue);
      expect(await service.discardScrap(77), isTrue);

      final wizard =
          (odoo.first('stock.warn.insufficient.qty.scrap.create')['args']
                  as List)
              .first;
      expect(wizard['scrap_move_id'], 77);
      expect(wizard, isNot(contains('scrap_id')));
      expect(odoo.first('stock.move.unlink')['args'], [
        [77],
      ]);
    });
  });

  group('A refused unbuild or scrap leaves no draft', () {
    final scrap = {'product_id': 12, 'scrap_qty': 2.0, 'production_id': 9};
    Never refuse(_) => throw OdooException({
      'message': 'Odoo Server Error',
      'data': {'message': 'You need to supply a lot number.'},
    });

    void on20() {
      odoo.on(
        'mrp.production.read',
        (_) => [
          {
            'id': 9,
            'name': 'MO/0001',
            'state': 'progress',
            'company_id': [1, 'My Company'],
            'location_src_id': [8, 'WH/Stock'],
            'location_dest_id': [11, 'WH/Output'],
          },
        ],
      );
      odoo.on(
        'res.company.read',
        (_) => [
          {
            'id': 1,
            'scrap_location_id': [11, 'Scrap'],
          },
        ],
      );
    }

    for (final major in [17, 18, 19, 20]) {
      test('Odoo $major: unbuild', () async {
        odoo.on('mrp.unbuild.create', (_) => 5);
        odoo.on('mrp.unbuild.action_validate', refuse);
        odoo.on('mrp.unbuild.unlink', (_) => true);

        final outcome = await serviceFor(major).unbuildMo([finishedMo({})]);

        expect(odoo.first('mrp.unbuild.unlink')['args'], [
          [5],
        ]);
        expect(
          (outcome as UnbuildFailed).message,
          'You need to supply a lot number.',
        );
      });

      test('Odoo $major: scrap', () async {
        final model = major == 20 ? 'stock.move' : 'stock.scrap';
        if (major == 20) on20();
        odoo.on('$model.create', (_) => 77);
        odoo.on(
          '$model.${major == 20 ? 'action_scrap' : 'action_validate'}',
          refuse,
        );
        odoo.on('$model.unlink', (_) => true);

        final result = await serviceFor(major).scrapMo(scrap);

        expect(odoo.first('$model.unlink')['args'], [
          [77],
        ]);
        expect(result.error, 'You need to supply a lot number.');
      });

      test('Odoo $major: scrap confirmed without enough stock', () async {
        final model = major == 20 ? 'stock.move' : 'stock.scrap';
        odoo.on('stock.warn.insufficient.qty.scrap.create', (_) => 31);
        odoo.on('stock.warn.insufficient.qty.scrap.action_done', refuse);
        odoo.on('$model.unlink', (_) => true);

        final result = await serviceFor(major).confirmInsufficientScrap(
          const InsufficientScrapWarning(
            scrapId: 77,
            productId: 12,
            quantity: 2,
            uomName: 'Units',
          ),
        );

        expect(odoo.first('$model.unlink')['args'], [
          [77],
        ]);
        expect(result.error, 'You need to supply a lot number.');
      });
    }

    test('an answer that is not understood removes the draft too', () async {
      odoo.on('stock.scrap.create', (_) => 3);
      odoo.on('stock.scrap.action_validate', (_) => false);
      odoo.on('stock.scrap.unlink', (_) => true);

      expect((await serviceFor(19).scrapMo(scrap)).success, isFalse);
      expect(odoo.methods, contains('stock.scrap.unlink'));
    });

    test('a draft that cannot be removed is mentioned', () async {
      odoo.on('mrp.unbuild.create', (_) => 5);
      odoo.on('mrp.unbuild.action_validate', refuse);
      odoo.on('mrp.unbuild.unlink', refuse);
      odoo.on('stock.scrap.create', (_) => 3);
      odoo.on('stock.scrap.action_validate', refuse);
      odoo.on('stock.scrap.unlink', refuse);
      final service = serviceFor(18);

      final unbuild = await service.unbuildMo([finishedMo({})]);
      final scrapped = await service.scrapMo(scrap);

      const message =
          'You need to supply a lot number. It may already be in Odoo, so '
          'check there before trying again.';
      expect((unbuild as UnbuildFailed).message, message);
      expect(scrapped.error, message);
    });

    test('the draft stays while the user is asked about the stock', () async {
      odoo.on('stock.scrap.create', (_) => 3);
      odoo.on(
        'stock.scrap.action_validate',
        (_) => {
          'res_model': 'stock.warn.insufficient.qty.scrap',
          'context': {'default_product_id': 12, 'default_quantity': 2.0},
        },
      );

      expect((await serviceFor(19).scrapMo(scrap)).warning, isNotNull);
      expect(odoo.methods, isNot(contains('stock.scrap.unlink')));
    });
  });

  group('Produced lot name (Product Move / Traceability pages)', () {
    test('Odoo 17/18 read the many2one pair', () async {
      final label = await serviceFor(18).producedLotLabel({
        'lot_producing_id': [31, 'LOT-31'],
      });
      expect(label, 'LOT-31');
      expect(odoo.calls, isEmpty);
    });

    test('Odoo 19/20 resolve lot_producing_ids to names', () async {
      odoo.on(
        'stock.lot.read',
        (_) => [
          {'id': 31, 'name': 'SN-1'},
          {'id': 32, 'name': 'SN-2'},
        ],
      );
      for (final major in [19, 20]) {
        odoo.calls.clear();
        final label = await serviceFor(major).producedLotLabel({
          'lot_producing_ids': [31, 32],
        });
        expect(label, 'SN-1, SN-2');
        expect(odoo.first('stock.lot.read')['args'], [
          [31, 32],
          ['name'],
        ]);
      }
    });

    test('no lot is a dash', () async {
      expect(
        await serviceFor(19).producedLotLabel({'lot_producing_ids': []}),
        '-',
      );
      expect(
        await serviceFor(17).producedLotLabel({'lot_producing_id': false}),
        '-',
      );
      expect(await serviceFor(20).producedLotLabel({}), '-');
    });
  });

  group('Work order status chip', () {
    // Odoo 19 replaced pending/waiting with `blocked` (mrp_workorder.py state
    // selection: blocked, ready, progress, done, cancel).
    testWidgets('labels the Odoo 19+ blocked state', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: buildStatusChip('blocked', false))),
      );
      expect(find.text('Blocked'), findsOneWidget);
    });

    test(
      'the Operations tab styles blocked (19+) and pending/waiting (17/18)',
      () {
        expect(workOrderStateStyle('blocked').text, 'Blocked');
        expect(workOrderStateStyle('blocked').color, Colors.amber);
        expect(workOrderStateStyle('pending').text, 'Waiting for another WO');
        expect(workOrderStateStyle('waiting').text, 'Waiting for Components');
        expect(workOrderStateStyle('ready').text, 'Ready');
        expect(workOrderStateStyle('progress').text, 'In Progress');
        expect(workOrderStateStyle('done').text, 'Done');
        expect(workOrderStateStyle('cancel').text, 'Cancelled');
        expect(workOrderStateStyle('weird').text, 'WEIRD');
        expect(workOrderStateStyle('-').text, '-');
      },
    );

    testWidgets('keeps the 17/18 pending state', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: buildStatusChip('pending', false))),
      );
      expect(find.text('Waiting for another WO'), findsOneWidget);
    });
  });
}
