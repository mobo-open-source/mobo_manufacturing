import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_lot_info.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/produce_outcome.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_production_service.dart';
import 'package:mobo_manufacturing_app/shared/models/odoo_wizard_action.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for the Odoo server: records every `call_kw` payload and answers
/// from a table keyed by `model.method`.
class FakeOdoo {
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

  Map<String, dynamic> call_(String key) =>
      calls.firstWhere((c) => '${c['model']}.${c['method']}' == key);
}

OdooException userError(String message) => OdooException({
  'code': 200,
  'message': 'Odoo Server Error',
  'data': {'name': 'odoo.exceptions.UserError', 'message': message},
});

Map<String, dynamic> wizardAction(String model, {Map<String, dynamic>? ctx}) =>
    {
      'type': 'ir.actions.act_window',
      'res_model': model,
      'target': 'new',
      'name': 'Wizard',
      'context': ctx ?? {},
    };

void main() {
  late FakeOdoo odoo;

  MoProductionService serviceFor(int major) =>
      MoProductionService(call: odoo.call, serverMajor: () async => major);

  MoLotInfo infoFor(
    int major, {
    String tracking = 'serial',
    num qty = 1,
    String state = 'confirmed',
  }) => MoLotInfo.fromMo({
    'id': 46,
    'state': state,
    'product_tracking': tracking,
    'product_qty': qty,
    'product_id': [12, 'Stool'],
    'company_id': [1, 'My Company'],
  }, major: major);

  setUp(() {
    odoo = FakeOdoo();
    // `userHasGroup` looks the signed-in user up; there is none in a unit test.
    SharedPreferences.setMockInitialValues({});
  });

  group('markDone', () {
    test('succeeds when Odoo returns true', () async {
      odoo.on('mrp.production.button_mark_done', (_) => true);

      final outcome = await serviceFor(19).markDone(46);

      expect(outcome, isA<ProduceDone>());
      expect(odoo.call_('mrp.production.button_mark_done')['args'], [
        [46],
      ]);
    });

    test('a redirect to the finished order is still success', () async {
      odoo.on(
        'mrp.production.button_mark_done',
        (_) => {
          'type': 'ir.actions.act_window',
          'res_model': 'mrp.production',
          'target': 'current',
        },
      );

      expect(await serviceFor(17).markDone(46), isA<ProduceDone>());
    });

    test('a backorder question is a wizard, not success', () async {
      odoo.on(
        'mrp.production.button_mark_done',
        (_) => wizardAction(
          'mrp.production.backorder',
          ctx: {
            'default_mrp_production_ids': [46],
          },
        ),
      );

      final outcome = await serviceFor(18).markDone(46);

      expect(outcome, isA<ProduceWizard>());
      final action = (outcome as ProduceWizard).action;
      expect(action.resModel, 'mrp.production.backorder');
      expect(action.defaults['mrp_production_ids'], [46]);
    });

    test('surfaces the missing-lot error text from Odoo', () async {
      odoo.on(
        'mrp.production.button_mark_done',
        (_) => throw userError(
          'You need to supply a Lot/Serial Number for product:\n'
          '- [D_0045_N] Stool (Navy)',
        ),
      );

      final outcome = await serviceFor(19).markDone(46);

      expect(outcome, isA<ProduceFailed>());
      expect(
        (outcome as ProduceFailed).message,
        contains('You need to supply a Lot/Serial Number for product'),
      );
      expect(outcome.message, contains('[D_0045_N] Stool (Navy)'));
    });
  });

  group('generateSerial', () {
    test('presses action_generate_serial', () async {
      odoo.on('mrp.production.action_generate_serial', (_) => null);

      expect(await serviceFor(17).generateSerial(46), isA<ProduceDone>());
      expect(odoo.call_('mrp.production.action_generate_serial')['args'], [
        [46],
      ]);
    });

    test('Odoo 19 answers a multi-unit serial order with the wizard', () async {
      odoo.on(
        'mrp.production.action_generate_serial',
        (_) => wizardAction(
          'mrp.production.serials',
          ctx: {'default_production_id': 46},
        ),
      );

      final outcome = await serviceFor(19).generateSerial(46);

      expect(outcome, isA<ProduceWizard>());
      expect(
        (outcome as ProduceWizard).action.resModel,
        'mrp.production.serials',
      );
    });

    test('a print action alongside the lot is still success', () async {
      odoo.on(
        'mrp.production.action_generate_serial',
        (_) => {'type': 'ir.actions.client', 'tag': 'do_multi_print'},
      );

      expect(await serviceFor(18).generateSerial(46), isA<ProduceDone>());
    });

    test('reports a refusal', () async {
      odoo.on(
        'mrp.production.action_generate_serial',
        (_) => throw userError(
          'Please set the first Serial Number or a default sequence',
        ),
      );

      final outcome = await serviceFor(17).generateSerial(46);

      expect(
        (outcome as ProduceFailed).message,
        'Please set the first Serial Number or a default sequence',
      );
    });
  });

  group('openSerialMassProduce (Odoo 17)', () {
    test('returns the wizard Odoo builds', () async {
      odoo.on(
        'mrp.production.action_serial_mass_produce_wizard',
        (_) => wizardAction('stock.assign.serial'),
      );

      expect(
        await serviceFor(17).openSerialMassProduce(46),
        isA<ProduceWizard>(),
      );
    });

    test('a declined call is a failure, not success', () async {
      odoo.on('mrp.production.action_serial_mass_produce_wizard', (_) => null);

      expect(
        await serviceFor(17).openSerialMassProduce(46),
        isA<ProduceFailed>(),
      );
    });
  });

  group('setProducingLots', () {
    setUp(() {
      odoo.on('mrp.production.write', (_) => true);
      odoo.on('mrp.production.set_qty_producing', (_) => true);
    });

    test('17/18 write the many2one and size a serial order', () async {
      final outcome = await serviceFor(
        17,
      ).setProducingLots(infoFor(17), 46, [7]);

      expect(outcome, isA<ProduceDone>());
      expect(odoo.call_('mrp.production.write')['args'], [
        [46],
        {'lot_producing_id': 7},
      ]);
      // The web client's onchange runs `_set_qty_producing` for serials.
      expect(odoo.methods, contains('mrp.production.set_qty_producing'));
    });

    test('a lot-tracked order skips the quantity step', () async {
      await serviceFor(
        18,
      ).setProducingLots(infoFor(18, tracking: 'lot', qty: 8), 46, [7]);

      expect(odoo.methods, ['mrp.production.write']);
    });

    test('clearing writes false on 17/18', () async {
      await serviceFor(18).clearProducingLots(infoFor(18), 46);

      expect(odoo.call_('mrp.production.write')['args'], [
        [46],
        {'lot_producing_id': false},
      ]);
      expect(odoo.methods, ['mrp.production.write']);
    });

    test('19 writes a many2many command and the serial count', () async {
      await serviceFor(19).setProducingLots(infoFor(19), 46, [7]);

      expect(odoo.call_('mrp.production.write')['args'], [
        [46],
        {
          'lot_producing_ids': [
            [
              6,
              0,
              [7],
            ],
          ],
          'qty_producing': 1,
        },
      ]);
      expect(odoo.methods, contains('mrp.production.set_qty_producing'));
    });

    test('19 clearing presses Odoo\'s own Clear button', () async {
      odoo.on('mrp.production.action_clear_lot_producing_ids', (_) => null);

      final outcome = await serviceFor(19).clearProducingLots(infoFor(19), 46);

      expect(outcome, isA<ProduceDone>());
      // The server action also resets qty_producing and the component
      // quantities, which a plain write would leave behind.
      expect(odoo.methods, ['mrp.production.action_clear_lot_producing_ids']);
    });

    test(
      'keeps the lot but reports it when quantities cannot follow',
      () async {
        odoo.on(
          'mrp.production.set_qty_producing',
          (_) => throw userError('Not enough components reserved.'),
        );

        final outcome = await serviceFor(
          17,
        ).setProducingLots(infoFor(17), 46, [7]);

        expect(
          (outcome as ProduceFailed).message,
          'Not enough components reserved.',
        );
        expect(odoo.methods, contains('mrp.production.write'));
      },
    );

    test('a refused write is reported', () async {
      odoo.on('mrp.production.write', (_) => throw userError('Access denied.'));

      final outcome = await serviceFor(
        17,
      ).setProducingLots(infoFor(17), 46, [7]);

      expect((outcome as ProduceFailed).message, 'Access denied.');
      expect(odoo.methods, ['mrp.production.write']);
    });
  });

  group('useLotNamed', () {
    setUp(() {
      odoo.on('mrp.production.write', (_) => true);
      odoo.on('mrp.production.set_qty_producing', (_) => true);
    });

    test('reuses a lot that already exists', () async {
      odoo.on(
        'stock.lot.search_read',
        (_) => [
          {'id': 31},
        ],
      );

      final outcome = await serviceFor(
        17,
      ).useLotNamed(infoFor(17, tracking: 'lot'), 46, ' LOT-9 ');

      expect(outcome, isA<ProduceDone>());
      expect(odoo.methods, ['stock.lot.search_read', 'mrp.production.write']);
      expect(odoo.call_('mrp.production.write')['args'], [
        [46],
        {'lot_producing_id': 31},
      ]);
      final domain =
          (odoo.call_('stock.lot.search_read')['args'] as List).first as List;
      expect(domain, contains(equals(['name', '=', 'LOT-9'])));
      expect(domain, contains(equals(['product_id', '=', 12])));
    });

    test('creates the lot for the order\'s product and company', () async {
      odoo.on('stock.lot.search_read', (_) => <dynamic>[]);
      odoo.on('stock.lot.create', (_) => 77);

      await serviceFor(
        18,
      ).useLotNamed(infoFor(18, tracking: 'lot'), 46, 'LOT-NEW');

      expect(odoo.call_('stock.lot.create')['args'], [
        {'name': 'LOT-NEW', 'product_id': 12, 'company_id': 1},
      ]);
      expect(odoo.call_('mrp.production.write')['args'], [
        [46],
        {'lot_producing_id': 77},
      ]);
    });

    test('Odoo 16 and older use the pre-rename lot model', () async {
      odoo.on(
        'stock.production.lot.search_read',
        (_) => [
          {'id': 3},
        ],
      );

      await serviceFor(
        16,
      ).useLotNamed(infoFor(16, tracking: 'lot'), 46, 'LOT-1');

      expect(odoo.methods.first, 'stock.production.lot.search_read');
    });

    test('rejects a blank name without calling Odoo', () async {
      final outcome = await serviceFor(17).useLotNamed(infoFor(17), 46, '   ');

      expect(outcome, isA<ProduceFailed>());
      expect(odoo.calls, isEmpty);
    });

    test('a duplicate-name refusal comes through', () async {
      odoo.on('stock.lot.search_read', (_) => <dynamic>[]);
      odoo.on(
        'stock.lot.create',
        (_) => throw userError(
          'The combination of serial number and product must be unique.',
        ),
      );

      final outcome = await serviceFor(17).useLotNamed(infoFor(17), 46, 'SN-1');

      expect((outcome as ProduceFailed).message, contains('must be unique'));
      expect(odoo.methods, isNot(contains('mrp.production.write')));
    });
  });

  group('loadProducingLots', () {
    test('17/18 need no round trip: the pair carries the name', () async {
      final info = MoLotInfo.fromMo({
        'state': 'confirmed',
        'product_tracking': 'lot',
        'lot_producing_id': [5, 'LOT-5'],
      }, major: 17);

      final lots = await serviceFor(17).loadProducingLots(info);

      expect(lots.map((l) => l.name), ['LOT-5']);
      expect(odoo.calls, isEmpty);
    });

    test('19 lets a failed read surface so the UI can say so', () async {
      odoo.on('stock.lot.read', (_) => throw userError('offline'));
      final info = MoLotInfo.fromMo({
        'state': 'confirmed',
        'product_tracking': 'serial',
        'product_qty': 2,
        'lot_producing_ids': [5, 6],
      }, major: 19);

      expect(serviceFor(19).loadProducingLots(info), throwsA(anything));
    });

    test('19 reads the names of the ids', () async {
      odoo.on(
        'stock.lot.read',
        (_) => [
          {'id': 5, 'name': 'SN-5'},
          {'id': 6, 'name': 'SN-6'},
        ],
      );
      final info = MoLotInfo.fromMo({
        'state': 'confirmed',
        'product_tracking': 'serial',
        'product_qty': 2,
        'lot_producing_ids': [5, 6],
      }, major: 19);

      final lots = await serviceFor(19).loadProducingLots(info);

      expect(lots.map((l) => l.name), ['SN-5', 'SN-6']);
      expect(odoo.call_('stock.lot.read')['args'], [
        [5, 6],
        ['name'],
      ]);
    });
  });

  group('runWizard', () {
    const backorder = OdooWizardAction(
      resModel: 'mrp.production.backorder',
      context: {
        'default_mrp_production_ids': [46],
        'always_backorder_mo_ids': [],
      },
    );

    test(
      'creates the wizard from the action context, then presses the button',
      () async {
        odoo.on('mrp.production.backorder.create', (_) => 9);
        odoo.on('mrp.production.backorder.action_backorder', (_) => true);

        final outcome = await serviceFor(
          19,
        ).runWizard(backorder, 'action_backorder');

        expect(outcome, isA<ProduceDone>());
        expect(odoo.methods, [
          'mrp.production.backorder.create',
          'mrp.production.backorder.action_backorder',
        ]);
        final create = odoo.call_('mrp.production.backorder.create');
        expect(create['args'], [<String, dynamic>{}]);
        expect(
          (create['kwargs'] as Map)['context'],
          containsPair('default_mrp_production_ids', [46]),
        );
        expect(
          odoo.call_('mrp.production.backorder.action_backorder')['args'],
          [
            [9],
          ],
        );
      },
    );

    test('reuses a wizard record Odoo already created', () async {
      odoo.on('mrp.consumption.warning.action_confirm', (_) => true);

      await serviceFor(17).runWizard(
        const OdooWizardAction(resModel: 'mrp.consumption.warning', resId: 4),
        'action_confirm',
      );

      expect(odoo.methods, ['mrp.consumption.warning.action_confirm']);
    });

    test('answering one wizard can raise the next', () async {
      odoo.on('mrp.consumption.warning.create', (_) => 2);
      odoo.on(
        'mrp.consumption.warning.action_confirm',
        (_) => wizardAction('mrp.production.backorder'),
      );

      final outcome = await serviceFor(18).runWizard(
        const OdooWizardAction(resModel: 'mrp.consumption.warning'),
        'action_confirm',
      );

      expect(outcome, isA<ProduceWizard>());
    });

    test('reports a refusal', () async {
      odoo.on('mrp.production.backorder.create', (_) => 9);
      odoo.on(
        'mrp.production.backorder.action_close_mo',
        (_) => throw userError('Something went wrong.'),
      );

      final outcome = await serviceFor(
        19,
      ).runWizard(backorder, 'action_close_mo');

      expect((outcome as ProduceFailed).message, 'Something went wrong.');
    });
  });

  group('userHasGroup', () {
    test('asks Odoo and honours the answer', () async {
      odoo.on('res.users.has_group', (_) => true);

      expect(
        await serviceFor(18).userHasGroup('mrp.group_mrp_manager'),
        isTrue,
      );
      expect(
        odoo.call_('res.users.has_group')['args'],
        contains('mrp.group_mrp_manager'),
      );
    });

    test('a failed lookup is treated as "no"', () async {
      odoo.on('res.users.has_group', (_) => throw userError('nope'));

      expect(
        await serviceFor(17).userHasGroup('mrp.group_mrp_manager'),
        isFalse,
      );
    });
  });
}
