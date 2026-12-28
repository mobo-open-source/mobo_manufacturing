import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/utils/odoo_error.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_state.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/service/mo_list_service.dart';
import 'package:mobo_manufacturing_app/MO/services/manufacturing_order_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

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

  Map<String, dynamic> callTo(String key) =>
      calls.firstWhere((c) => '${c['model']}.${c['method']}' == key);
}

void main() {
  late FakeOdoo odoo;

  setUp(() => odoo = FakeOdoo());

  group('ManufacturingOrderService paging', () {
    ManufacturingOrderService service() =>
        ManufacturingOrderService(call: odoo.call);

    setUp(
      () => odoo.on(
        'mrp.production.search_read',
        (_) => <Map<String, dynamic>>[],
      ),
    );

    // Odoo 17-19 read `limit: 0` as "no limit", but Odoo 20's Query writes
    // `LIMIT 0` (odoo/orm/query.py) and the server answers with no rows, which
    // emptied the calendar and graph — they ask for every order.
    test('a page size of 0 sends neither limit nor offset', () async {
      await service().fetchManufacturingOrders(0, 0);

      final kwargs = odoo.callTo('mrp.production.search_read')['kwargs'] as Map;
      expect(kwargs.containsKey('limit'), isFalse);
      expect(kwargs.containsKey('offset'), isFalse);
    });

    test('a real page still sends limit and offset', () async {
      await service().fetchManufacturingOrders(2, 40);

      final kwargs = odoo.callTo('mrp.production.search_read')['kwargs'] as Map;
      expect(kwargs['limit'], 40);
      expect(kwargs['offset'], 80);
    });

    test('the calendar view sends no paging keys', () async {
      await service().fetchManufacturingOrders(0, 40, selectedView: 'calendar');

      final kwargs = odoo.callTo('mrp.production.search_read')['kwargs'] as Map;
      expect(kwargs.containsKey('limit'), isFalse);
    });
  });

  // Odoo's Manufacturing Orders action (`mrp_production_action`) lists only the
  // orders of an active operation type, so a list or a count without that rule
  // is longer than the one Odoo shows.
  group('ManufacturingOrderService base domain', () {
    const archivedTypeRule = ['picking_type_id.active', '=', true];

    ManufacturingOrderService service() =>
        ManufacturingOrderService(call: odoo.call);

    List domainOf(String key) => (odoo.callTo(key)['args'] as List).first;

    test('the list leaves out orders of an archived operation type', () async {
      odoo.on('mrp.production.search_read', (_) => <Map<String, dynamic>>[]);

      await service().fetchManufacturingOrders(0, 40);

      expect(domainOf('mrp.production.search_read'), [archivedTypeRule]);
    });

    test(
      'the count leaves them out too, so it is the list\'s length',
      () async {
        odoo.on('mrp.production.search_count', (_) => 3);

        await service().fetchManufacturingOrdersCount(
          0,
          40,
          searchTerm: 'WH',
          selectedFilters: ['progress'],
        );

        final domain = domainOf('mrp.production.search_count');
        expect(domain, contains(equals(archivedTypeRule)));
        expect(domain, contains(equals(['state', '=', 'progress'])));
        expect(
          domain.where(
            (leaf) => leaf is List && leaf.first == 'picking_type_id.active',
          ),
          hasLength(1),
        );
      },
    );
  });

  group('ManufacturingOrderService work order buttons', () {
    // `button_start` and `button_pending` return None from Odoo 18, so the old
    // `response != null` check reported a successful start as a failure.
    test('start and pause succeed when Odoo returns None', () async {
      odoo.on('mrp.workorder.button_start', (_) => null);
      odoo.on('mrp.workorder.button_pending', (_) => null);
      final service = ManufacturingOrderService(call: odoo.call);

      expect(await service.startWorkOrder(1, 7), isTrue);
      expect(await service.pauseWorkOrder(1, 7), isTrue);
    });

    test('start and pause report a server error as a failure', () async {
      odoo.on('mrp.workorder.button_start', (_) => throw OdooException({}));
      odoo.on('mrp.workorder.button_pending', (_) => throw OdooException({}));
      final service = ManufacturingOrderService(call: odoo.call);

      expect(await service.startWorkOrder(1, 7), isFalse);
      expect(await service.pauseWorkOrder(1, 7), isFalse);
    });
  });

  group('MoListService.createNewManufacturingOrder', () {
    Map<String, dynamic> moData({int? bomId = 5, int count = 1}) => {
      'moCreate': {
        'product_id': 11,
        'product_qty': 2,
        'bom_id': bomId,
        'user_id': 1,
        'date_start': '2026-10-05',
        'date_finished': '2026-10-06',
      },
      'productData': [
        {'product_id': 21, 'product_uom_qty': 4.0},
      ],
      'workOrderData': [
        for (var i = 0; i < count; i++)
          {
            'name': 'Cut $i',
            'workcenter_id': 3,
            'duration_expected': 30.0,
            'product_uom_id': 1,
          },
      ],
    };

    MoListService service({required bool hasWorkOrderUom}) => MoListService(
      call: odoo.call,
      hasField: (model, field) async =>
          hasWorkOrderUom &&
          model == 'mrp.workorder' &&
          field == 'product_uom_id',
    );

    List<dynamic> workOrderVals() {
      final created = odoo.callTo('mrp.production.create');
      final vals = (created['args'] as List).first as Map;
      return (vals['workorder_ids'] as List)
          .map((command) => (command as List)[2] as Map<String, dynamic>)
          .toList();
    }

    setUp(() => odoo.on('mrp.production.create', (_) => 99));

    // Odoo 20 renamed it `uom_id` (a related field); `create()` raises
    // "Invalid field 'product_uom_id'" for the unknown key, failing the order.
    test('Odoo 20: leaves product_uom_id off the work orders', () async {
      final ok = await service(
        hasWorkOrderUom: false,
      ).createNewManufacturingOrder(moData());

      expect(ok, isTrue);
      expect(workOrderVals().single.containsKey('product_uom_id'), isFalse);
      expect(odoo.methods, ['mrp.production.create']);
    });

    // 17/18 require the unit; the MO takes its BoM's, so the work order must
    // too instead of a hard-coded id 1 (a mismatch makes producing a kg
    // product fail with a UoM category error).
    test('17-19: uses the BoM unit, not a hard-coded 1', () async {
      odoo.on(
        'mrp.bom.read',
        (_) => [
          {
            'id': 5,
            'product_uom_id': [9, 'kg'],
          },
        ],
      );

      final ok = await service(
        hasWorkOrderUom: true,
      ).createNewManufacturingOrder(moData());

      expect(ok, isTrue);
      expect(workOrderVals().single['product_uom_id'], 9);
      final read = odoo.callTo('mrp.bom.read');
      expect(read['args'], [
        [5],
        ['product_uom_id'],
      ]);
    });

    test('17-19: with no BoM, uses the product unit', () async {
      odoo.on(
        'product.product.read',
        (_) => [
          {
            'id': 11,
            'uom_id': [4, 'Dozen'],
          },
        ],
      );

      await service(
        hasWorkOrderUom: true,
      ).createNewManufacturingOrder(moData(bomId: null));

      expect(odoo.methods, isNot(contains('mrp.bom.read')));
      expect(workOrderVals().single['product_uom_id'], 4);
    });

    test(
      '17-19: falls back to the form value when the unit is unreadable',
      () async {
        odoo.on('mrp.bom.read', (_) => throw OdooException({}));
        odoo.on('product.product.read', (_) => throw OdooException({}));

        final ok = await service(
          hasWorkOrderUom: true,
        ).createNewManufacturingOrder(moData());

        expect(ok, isTrue);
        expect(workOrderVals().single['product_uom_id'], 1);
      },
    );

    test('an order with no work orders makes no unit lookups', () async {
      final ok = await service(
        hasWorkOrderUom: true,
      ).createNewManufacturingOrder(moData(count: 0));

      expect(ok, isTrue);
      expect(odoo.methods, ['mrp.production.create']);
    });

    test('sends the components and work orders with the order', () async {
      await service(
        hasWorkOrderUom: false,
      ).createNewManufacturingOrder(moData(count: 2));

      final vals =
          (odoo.callTo('mrp.production.create')['args'] as List).first as Map;
      expect(vals['product_id'], 11);
      expect(vals['bom_id'], 5);
      expect(vals['move_raw_ids'], [
        [
          0,
          0,
          {'product_id': 21, 'product_uom_qty': 4.0},
        ],
      ]);
      expect((vals['workorder_ids'] as List), hasLength(2));
    });

    test('lets Odoo\'s error through, so its reason can be shown', () async {
      odoo.on(
        'mrp.production.create',
        (_) => throw OdooException({
          'code': 200,
          'message': 'Odoo Server Error',
          'data': {
            'name': 'odoo.exceptions.UserError',
            'message': 'You cannot produce more than the quantity to produce.',
          },
        }),
      );

      await expectLater(
        service(hasWorkOrderUom: false).createNewManufacturingOrder(moData()),
        throwsA(
          isA<OdooException>().having(
            (e) => odooErrorMessage(e, fallback: ''),
            'message',
            'You cannot produce more than the quantity to produce.',
          ),
        ),
      );
    });
  });

  group('MoListService.schedule', () {
    MoListService service() => MoListService(call: odoo.call);

    // `action_schedule_activities` returns None on 17, 18, 19 and 20.
    test('succeeds although action_schedule_activities returns None', () async {
      odoo.on('mail.activity.schedule.create', (_) => 12);
      odoo.on('mail.activity.schedule.action_schedule_activities', (_) => null);

      expect(await service().schedule({'res_model': 'mrp.production'}), isTrue);
      expect(
        odoo.callTo(
          'mail.activity.schedule.action_schedule_activities',
        )['args'],
        [
          [12],
        ],
      );
    });

    test('fails when the wizard raises', () async {
      odoo.on('mail.activity.schedule.create', (_) => 12);
      odoo.on(
        'mail.activity.schedule.action_schedule_activities',
        (_) => throw OdooException({}),
      );

      expect(await service().schedule({}), isFalse);
    });
  });

  group('MOListLoaded.withGroupedData by procurement group', () {
    MOListLoaded stateFor(List<Map<String, dynamic>> items) => MOListLoaded(
      moItems: items,
      userTz: 'UTC',
      selectedGroupBy: 'group',
    ).withGroupedData();

    List<String> names(MOListLoaded state) => [
      for (final g in state.groupedMos) g['group'] as String,
    ];

    test('17/18 read procurement_group_id', () {
      final state = stateFor([
        {
          'id': 1,
          'procurement_group_id': [4, 'WH/MO/00001'],
        },
        {
          'id': 2,
          'procurement_group_id': [4, 'WH/MO/00001'],
        },
      ]);

      expect(names(state), ['WH/MO/00001']);
      expect(state.groupedMos.single['mos'], hasLength(2));
    });

    // The procurement.group model is gone in 19; production_group_id replaced it.
    test('19/20 read production_group_id', () {
      final state = stateFor([
        {
          'id': 1,
          'production_group_id': [8, 'WH/MO/00007'],
        },
        {
          'id': 2,
          'production_group_id': [9, 'WH/MO/00008'],
        },
      ]);

      expect(names(state), ['WH/MO/00007', 'WH/MO/00008']);
    });

    // Odoo sends `false` for an empty many2one; indexing it used to throw.
    test('an empty or missing group falls under "No Group"', () {
      final state = stateFor([
        {'id': 1, 'procurement_group_id': false},
        {'id': 2, 'production_group_id': false},
        {'id': 3},
      ]);

      expect(names(state), ['No Group']);
      expect(state.groupedMos.single['mos'], hasLength(3));
    });
  });
}
