import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/produce_outcome.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/serial_wizard_service.dart';
import 'package:mobo_manufacturing_app/shared/models/odoo_wizard_action.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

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
}

SerialWizardSession session(SerialWizardKind kind, {double expected = 5}) =>
    SerialWizardSession(
      kind: kind,
      action: OdooWizardAction(resModel: kind.model),
      productionId: 46,
      productionName: 'WH/MO/00046',
      productName: 'Stool',
      productId: 12,
      companyId: 1,
      wizardId: kind == SerialWizardKind.assignSerial ? null : 3,
      expectedQty: expected,
      firstSerial: 'SN001',
      count: expected.toInt(),
      initialSerials: const [],
      warning: null,
    );

void main() {
  group('SerialWizardKind', () {
    test('maps each wizard model of 17/18/19', () {
      expect(
        SerialWizardKind.forModel('stock.assign.serial'),
        SerialWizardKind.assignSerial,
      );
      expect(
        SerialWizardKind.forModel('mrp.batch.produce'),
        SerialWizardKind.batchProduce,
      );
      expect(
        SerialWizardKind.forModel('mrp.production.serials'),
        SerialWizardKind.productionSerials,
      );
      expect(SerialWizardKind.forModel('mrp.production.backorder'), isNull);
    });
  });

  group('generate', () {
    test('17 appends to what is already typed', () {
      final s = session(SerialWizardKind.assignSerial);
      expect(
        s.generate(first: 'SN003', count: 2, current: ['SN001', 'SN002']),
        ['SN001', 'SN002', 'SN003', 'SN004'],
      );
    });

    test('18 replaces the box', () {
      final s = session(SerialWizardKind.batchProduce);
      expect(s.generate(first: 'SN010', count: 2, current: ['OLD']), [
        'SN010',
        'SN011',
      ]);
    });

    test('19 replaces the box and drops repeats', () {
      final s = session(SerialWizardKind.productionSerials);
      expect(s.generate(first: 'SN010', count: 3, current: ['OLD']), [
        'SN010',
        'SN011',
        'SN012',
      ]);
    });

    test(
      'uses the same series rule as Odoo for a product code like D_0045_N',
      () {
        final s = session(SerialWizardKind.batchProduce);
        expect(s.generate(first: 'D_0045_N', count: 3), [
          'D_0045_N',
          'D_0046_N',
          'D_0047_N',
        ]);
      },
    );
  });

  group('validate', () {
    final s = session(SerialWizardKind.assignSerial, expected: 3);

    test('accepts up to the quantity to produce', () {
      expect(s.validate([]), isNull);
      expect(s.validate(['A', 'B']), isNull);
      expect(s.validate(['A', 'B', 'C']), isNull);
    });

    test('rejects repeated numbers with Odoo\'s wording', () {
      expect(s.validate(['A', 'B', 'A']), 'Duplicate Serial Numbers (A)');
    });

    test('rejects more numbers than units', () {
      expect(
        s.validate(['A', 'B', 'C', 'D']),
        'There are more Serial Numbers than the Quantity to Produce',
      );
    });
  });

  group('footer buttons', () {
    List<String> labels(SerialWizardSession s, int n) =>
        s.optionsFor(n).map((o) => o.label).toList();

    test('17: Apply only when every unit has a number', () {
      final s = session(SerialWizardKind.assignSerial, expected: 5);
      expect(labels(s, 5), ['Apply']);
      expect(s.optionsFor(5).single.method, 'apply');
    });

    test('17: fewer numbers offer a backorder choice', () {
      final s = session(SerialWizardKind.assignSerial, expected: 5);
      expect(labels(s, 3), ['Create Backorder', 'No Backorder']);
      expect(s.optionsFor(3).map((o) => o.method), [
        'create_backorder',
        'no_backorder',
      ]);
    });

    test('17: nothing to press with no numbers', () {
      final s = session(SerialWizardKind.assignSerial);
      expect(s.optionsFor(0), isEmpty);
    });

    test('18: Produce and Prepare MO', () {
      final s = session(SerialWizardKind.batchProduce);
      expect(s.optionsFor(2).map((o) => o.method), [
        'action_done',
        'action_prepare',
      ]);
      expect(labels(s, 2), ['Produce', 'Prepare MO']);
    });

    test('19: Apply and Prepare MO', () {
      final s = session(SerialWizardKind.productionSerials);
      expect(s.optionsFor(2).map((o) => o.method), [
        'action_apply',
        'action_split_and_assign_serials',
      ]);
      expect(labels(s, 2), ['Apply', 'Prepare MO']);
    });

    test('exactly one button is the primary action', () {
      for (final kind in SerialWizardKind.values) {
        final options = session(kind, expected: 5).optionsFor(3);
        expect(options.where((o) => o.primary), hasLength(1), reason: '$kind');
      }
    });
  });

  group('open', () {
    late _FakeOdoo odoo;
    late SerialWizardService service;

    setUp(() {
      odoo = _FakeOdoo();
      service = SerialWizardService(call: odoo.call);
      odoo.on(
        'mrp.production.read',
        (_) => [
          {
            'id': 46,
            'display_name': 'WH/MO/00046',
            'product_id': [12, 'Stool'],
            'company_id': [1, 'My Company'],
            'product_qty': 5.0,
          },
        ],
      );
    });

    test('17 takes its defaults from the action context', () async {
      final action = OdooWizardAction(
        resModel: 'stock.assign.serial',
        context: {
          'default_production_id': 46,
          'default_expected_qty': 5.0,
          'default_next_serial_number': 'SN006',
          'default_next_serial_count': 5.0,
          'default_multiple_lot_components_names': 'Cotton, Wood',
        },
      );

      final session = await service.open(action);

      expect(session.kind, SerialWizardKind.assignSerial);
      expect(session.firstSerial, 'SN006');
      expect(session.count, 5);
      expect(session.expectedQty, 5);
      expect(session.productName, 'Stool');
      expect(session.productionName, 'WH/MO/00046');
      expect(session.warning, contains('Cotton, Wood'));
      expect(session.wizardId, isNull, reason: 'created when applied');
      expect(odoo.methods, ['mrp.production.read']);
    });

    test('17: no previous lot means no suggested first number', () async {
      final session = await service.open(
        const OdooWizardAction(
          resModel: 'stock.assign.serial',
          context: {
            'default_production_id': 46,
            'default_expected_qty': 5.0,
            // Odoo sends `false` when the product has no lot yet.
            'default_next_serial_number': false,
            'default_next_serial_count': 5.0,
          },
        ),
      );

      expect(session.firstSerial, isEmpty);
    });

    test(
      '18 creates the wizard and reads Odoo\'s computed first serial',
      () async {
        odoo.on('mrp.batch.produce.create', (_) => 3);
        odoo.on(
          'mrp.batch.produce.read',
          (_) => [
            {'id': 3, 'lot_name': 'SN006', 'lot_qty': 5},
          ],
        );

        final session = await service.open(
          const OdooWizardAction(
            resModel: 'mrp.batch.produce',
            context: {'default_production_id': 46},
          ),
        );

        expect(session.kind, SerialWizardKind.batchProduce);
        expect(session.wizardId, 3);
        expect(session.firstSerial, 'SN006');
        expect(session.count, 5);
        expect(session.expectedQty, 5);
        expect(
          (odoo.first('mrp.batch.produce.create')['kwargs'] as Map)['context'],
          containsPair('default_production_id', 46),
        );
      },
    );

    test('19 also reads the serial numbers already on the order', () async {
      odoo.on('mrp.production.serials.create', (_) => 3);
      odoo.on(
        'mrp.production.serials.read',
        (_) => [
          {
            'id': 3,
            'lot_name': 'SN001',
            'lot_quantity': 5,
            'serial_numbers': 'SN001\nSN002\n',
          },
        ],
      );

      final session = await service.open(
        const OdooWizardAction(
          resModel: 'mrp.production.serials',
          context: {'default_production_id': 46},
        ),
      );

      expect(session.kind, SerialWizardKind.productionSerials);
      expect(session.initialSerials, ['SN001', 'SN002']);
      expect(session.firstSerial, 'SN001');
    });

    test('refuses a model that is not a serial wizard', () async {
      expect(
        () => service.open(
          const OdooWizardAction(resModel: 'mrp.production.backorder'),
        ),
        throwsStateError,
      );
    });
  });

  group('existingSerials (17)', () {
    test('asks for lots of the product and company with those names', () async {
      final odoo = _FakeOdoo()
        ..on(
          'stock.lot.search_read',
          (_) => [
            {'name': 'SN002'},
          ],
        );
      final service = SerialWizardService(call: odoo.call);

      final existing = await service.existingSerials(
        session(SerialWizardKind.assignSerial),
        ['SN001', 'SN002'],
      );

      expect(existing, ['SN002']);
      final domain =
          (odoo.first('stock.lot.search_read')['args'] as List).first as List;
      expect(domain, contains(equals(['product_id', '=', 12])));
      expect(
        domain,
        contains(
          equals([
            'name',
            'in',
            ['SN001', 'SN002'],
          ]),
        ),
      );
    });

    test('nothing to look up for an empty list', () async {
      final odoo = _FakeOdoo();
      final service = SerialWizardService(call: odoo.call);

      expect(
        await service.existingSerials(
          session(SerialWizardKind.assignSerial),
          [],
        ),
        isEmpty,
      );
      expect(odoo.calls, isEmpty);
    });
  });

  group('apply', () {
    late _FakeOdoo odoo;
    late SerialWizardService service;

    setUp(() {
      odoo = _FakeOdoo();
      service = SerialWizardService(call: odoo.call);
    });

    test(
      '17 creates the wizard with the numbers, then presses the button',
      () async {
        odoo.on('stock.assign.serial.create', (_) => 8);
        odoo.on('stock.assign.serial.apply', (_) => null);
        final s = session(SerialWizardKind.assignSerial, expected: 2);

        final outcome = await service.apply(
          s,
          s.optionsFor(2).single,
          ['SN001', 'SN002'],
          first: 'SN001',
          count: 2,
        );

        expect(outcome, isA<ProduceDone>());
        final vals =
            (odoo.first('stock.assign.serial.create')['args'] as List).first
                as Map;
        expect(vals['production_id'], 46);
        expect(vals['serial_numbers'], 'SN001\nSN002');
        expect(vals['produced_qty'], 2);
        expect(vals['next_serial_number'], 'SN001');
        expect(vals['next_serial_count'], 2);
        expect(vals['show_apply'], isTrue);
        expect(vals['show_backorders'], isFalse);
        expect(vals['mark_as_done'], isFalse);
        expect(odoo.first('stock.assign.serial.apply')['args'], [
          [8],
        ]);
      },
    );

    test(
      '17 keeps its mandatory First SN and a valid count when boxes are blank',
      () async {
        odoo.on('stock.assign.serial.create', (_) => 8);
        odoo.on('stock.assign.serial.create_backorder', (_) => null);
        final s = session(SerialWizardKind.assignSerial, expected: 5);

        await service.apply(
          s,
          s.optionsFor(2).first,
          ['SN001', 'SN002'],
          first: '  ',
          count: 0,
        );

        final vals =
            (odoo.first('stock.assign.serial.create')['args'] as List).first
                as Map;
        expect(vals['next_serial_number'], 'SN001');
        expect(
          vals['next_serial_count'],
          2,
          reason: '_check_next_serial_count >= 1',
        );
        expect(vals['show_apply'], isFalse);
        expect(vals['show_backorders'], isTrue);
      },
    );

    test('17 honours mark_as_done from the opening button', () async {
      odoo.on('stock.assign.serial.create', (_) => 8);
      odoo.on('stock.assign.serial.apply', (_) => null);
      final s = SerialWizardSession(
        kind: SerialWizardKind.assignSerial,
        action: const OdooWizardAction(
          resModel: 'stock.assign.serial',
          context: {'default_mark_as_done': true},
        ),
        productionId: 46,
        productionName: 'MO',
        productName: 'P',
        productId: 12,
        companyId: 1,
        wizardId: null,
        expectedQty: 1,
        firstSerial: '',
        count: 1,
        initialSerials: const [],
        warning: null,
      );

      await service.apply(
        s,
        s.optionsFor(1).single,
        ['SN001'],
        first: '',
        count: 1,
      );

      final vals =
          (odoo.first('stock.assign.serial.create')['args'] as List).first
              as Map;
      expect(vals['mark_as_done'], isTrue);
    });

    test('18 writes the text then presses Produce', () async {
      odoo.on('mrp.batch.produce.write', (_) => true);
      odoo.on('mrp.batch.produce.action_done', (_) => true);
      final s = session(SerialWizardKind.batchProduce);

      final outcome = await service.apply(
        s,
        s.optionsFor(2).first,
        ['SN001', 'SN002'],
        first: 'SN001',
        count: 2,
      );

      expect(outcome, isA<ProduceDone>());
      expect(odoo.first('mrp.batch.produce.write')['args'], [
        [3],
        {'production_text': 'SN001\nSN002', 'lot_name': 'SN001', 'lot_qty': 2},
      ]);
      expect(odoo.methods.last, 'mrp.batch.produce.action_done');
    });

    test('18 Produce may lead to the backorder question', () async {
      odoo.on('mrp.batch.produce.write', (_) => true);
      odoo.on(
        'mrp.batch.produce.action_done',
        (_) => {
          'type': 'ir.actions.act_window',
          'target': 'new',
          'res_model': 'mrp.production.backorder',
          'context': {},
        },
      );
      final s = session(SerialWizardKind.batchProduce);

      final outcome = await service.apply(
        s,
        s.optionsFor(1).first,
        ['SN001'],
        first: 'SN001',
        count: 1,
      );

      expect(outcome, isA<ProduceWizard>());
    });

    test('19 writes the serials then presses Apply', () async {
      odoo.on('mrp.production.serials.write', (_) => true);
      odoo.on(
        'mrp.production.serials.action_apply',
        (_) => {'type': 'ir.actions.act_window_close'},
      );
      final s = session(SerialWizardKind.productionSerials);

      final outcome = await service.apply(
        s,
        s.optionsFor(2).first,
        ['SN001', 'SN002'],
        first: 'SN001',
        count: 2,
      );

      expect(outcome, isA<ProduceDone>());
      expect(odoo.first('mrp.production.serials.write')['args'], [
        [3],
        {
          'serial_numbers': 'SN001\nSN002',
          'lot_name': 'SN001',
          'lot_quantity': 2,
        },
      ]);
    });

    test('19 Prepare MO presses the split button', () async {
      odoo.on('mrp.production.serials.write', (_) => true);
      odoo.on(
        'mrp.production.serials.action_split_and_assign_serials',
        (_) => {'type': 'ir.actions.act_window_close'},
      );
      final s = session(SerialWizardKind.productionSerials);

      await service.apply(
        s,
        s.optionsFor(2).last,
        ['SN001', 'SN002'],
        first: 'SN001',
        count: 2,
      );

      expect(
        odoo.methods.last,
        'mrp.production.serials.action_split_and_assign_serials',
      );
    });

    test('passes the action\'s context to every wizard call', () async {
      odoo.on('mrp.production.serials.write', (_) => true);
      odoo.on('mrp.production.serials.action_apply', (_) => true);
      final s = SerialWizardSession(
        kind: SerialWizardKind.productionSerials,
        action: const OdooWizardAction(
          resModel: 'mrp.production.serials',
          context: {'default_production_id': 46, 'default_workorder_id': 7},
        ),
        productionId: 46,
        productionName: 'MO',
        productName: 'P',
        productId: 12,
        companyId: 1,
        wizardId: 3,
        expectedQty: 2,
        firstSerial: '',
        count: 2,
        initialSerials: const [],
        warning: null,
      );

      await service.apply(
        s,
        s.optionsFor(1).first,
        ['SN001'],
        first: '',
        count: 1,
      );

      for (final call in odoo.calls) {
        expect(
          (call['kwargs'] as Map)['context'],
          containsPair('default_workorder_id', 7),
        );
      }
    });

    test('surfaces Odoo\'s refusal', () async {
      odoo.on('mrp.production.serials.write', (_) => true);
      odoo.on(
        'mrp.production.serials.action_apply',
        (_) => throw OdooException({
          'data': {'message': 'No valid serial numbers provided.'},
        }),
      );
      final s = session(SerialWizardKind.productionSerials);

      final outcome = await service.apply(
        s,
        s.optionsFor(1).first,
        ['SN001'],
        first: 'SN001',
        count: 1,
      );

      expect(
        (outcome as ProduceFailed).message,
        'No valid serial numbers provided.',
      );
    });
  });
}
