import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/work_center.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/lost_wo_reason.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/work_order.dart';
import 'package:mobo_manufacturing_app/WorkOrders/providers/work_order_provider.dart'
    hide PaginatedWorkOrders;
import 'package:mobo_manufacturing_app/WorkOrders/service/work_order_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

class MockWorkOrderService extends Mock implements WorkOrderService {}

/// `mrp.workorder.state` as `fields_get(['state'], ['selection'])` returns it.
Map<String, dynamic> stateSelection(List<String> keys) => {
  'state': {
    'selection': [
      for (final k in keys) [k, k],
    ],
  },
};

const odoo17And18States = [
  'pending',
  'waiting',
  'ready',
  'progress',
  'done',
  'cancel',
];
const odoo19And20States = ['blocked', 'ready', 'progress', 'done', 'cancel'];

void main() {
  group('WorkOrderService.readyExcludesDraftOrders', () {
    Map<String, dynamic> searchView(String readyFilter) => {
      'views': {
        'search': {
          'arch':
              '<search><filter string="Blocked" name="blocked" '
              'domain="[(\'state\',\'=\',\'blocked\')]"/>$readyFilter</search>',
        },
      },
    };

    test('Odoo 20: its To Do filter excludes draft MOs', () async {
      final service = WorkOrderService(
        call: (_) async => searchView(
          '<filter string="To Do" name="ready" '
          'domain="[(\'production_state\', \'!=\', \'draft\'), '
          '(\'state\',\'=\',\'ready\')]"/>',
        ),
      );

      expect(await service.readyExcludesDraftOrders(), isTrue);
    });

    test('Odoo 19: its To Do filter is just state = ready', () async {
      final service = WorkOrderService(
        call: (_) async => searchView(
          '<filter string="To Do" name="ready" '
          'domain="[(\'state\',\'=\',\'ready\')]"/>',
        ),
      );

      expect(await service.readyExcludesDraftOrders(), isFalse);
    });

    test('asks the work order search view, once', () async {
      final calls = <Map<String, dynamic>>[];
      final service = WorkOrderService(
        call: (payload) async {
          calls.add(payload);
          return searchView(
            '<filter string="To Do" name="ready" '
            'domain="[(\'state\',\'=\',\'ready\')]"/>',
          );
        },
      );

      await service.readyExcludesDraftOrders();
      await service.readyExcludesDraftOrders();

      expect(calls, hasLength(1));
      expect(calls.single['model'], 'mrp.workorder');
      expect(calls.single['method'], 'get_views');
    });

    test('throws when the filter is not in the view', () async {
      final service = WorkOrderService(call: (_) async => searchView(''));

      await expectLater(service.readyExcludesDraftOrders(), throwsException);
    });
  });

  group('WorkOrderService.usesBlockedState', () {
    test('17/18 states (pending, waiting) are not blocked-based', () async {
      final service = WorkOrderService(
        call: (_) async => stateSelection(odoo17And18States),
      );

      expect(await service.usesBlockedState(), isFalse);
    });

    test('19/20 states (blocked) are blocked-based', () async {
      final service = WorkOrderService(
        call: (_) async => stateSelection(odoo19And20States),
      );

      expect(await service.usesBlockedState(), isTrue);
    });

    test('asks fields_get for the state selection, once', () async {
      final calls = <Map<String, dynamic>>[];
      final service = WorkOrderService(
        call: (payload) async {
          calls.add(payload);
          return stateSelection(odoo19And20States);
        },
      );

      await service.usesBlockedState();
      await service.usesBlockedState();

      expect(calls, hasLength(1));
      expect(calls.single['model'], 'mrp.workorder');
      expect(calls.single['method'], 'fields_get');
      expect(calls.single['args'], [
        ['state'],
        ['selection'],
      ]);
    });

    test(
      'throws, and does not cache, when the selection is unreadable',
      () async {
        var answer = <String, dynamic>{};
        final service = WorkOrderService(call: (_) async => answer);

        await expectLater(service.usesBlockedState(), throwsException);

        answer = stateSelection(odoo19And20States);
        expect(await service.usesBlockedState(), isTrue);
      },
    );

    test('propagates a server error', () async {
      final service = WorkOrderService(
        call: (_) async => throw OdooException({}),
      );

      await expectLater(
        service.usesBlockedState(),
        throwsA(isA<OdooException>()),
      );
    });
  });

  group('WorkOrder.fromJson', () {
    Map<String, dynamic> row({Map<String, dynamic> extra = const {}}) => {
      'id': 1,
      'name': 'Cut',
      'state': 'ready',
      'production_id': [2, 'WH/MO/00002'],
      'workcenter_id': [3, 'Saw'],
      'product_id': [4, 'Plank'],
      'duration_expected': 60.0,
      'duration': 0.0,
      ...extra,
    };

    // The list asks for `qty_remaining`; the model read a `quantity` key that
    // mrp.workorder has never had, so every card said "0.0 Units".
    test('reads the quantity from qty_remaining', () {
      expect(
        WorkOrder.fromJson(row(extra: {'qty_remaining': 5.0})).quantity,
        5.0,
      );
    });

    test('a missing or non-numeric quantity is 0', () {
      expect(WorkOrder.fromJson(row()).quantity, 0.0);
      expect(
        WorkOrder.fromJson(row(extra: {'qty_remaining': false})).quantity,
        0.0,
      );
    });

    test('keeps the 19/20 blocked state as the status', () {
      expect(
        WorkOrder.fromJson(row(extra: {'state': 'blocked'})).status,
        'blocked',
      );
    });
  });

  group('WorkOrderProvider status filters', () {
    late MockWorkOrderService service;
    late WorkOrderProvider provider;

    setUp(() {
      service = MockWorkOrderService();
      provider = WorkOrderProvider(service);

      when(() => service.initializeClient()).thenAnswer((_) async {});
      when(
        () => service.fetchWorkCenter(),
      ).thenAnswer((_) async => <WorkCenter>[]);
      when(
        () => service.loadLostReason(),
      ).thenAnswer((_) async => <LostWoReason>[]);
      when(
        () => service.fetchWorkOrdersPaginated(
          page: any(named: 'page'),
          search: any(named: 'search'),
          domain: any(named: 'domain'),
        ),
      ).thenAnswer(
        (_) async => PaginatedWorkOrders(
          items: <WorkOrder>[],
          totalCount: 0,
          page: 0,
          itemsPerPage: WorkOrderService.itemsPerPage,
        ),
      );
    });

    Future<void> initializeOn({required bool blockedState}) async {
      when(
        () => service.usesBlockedState(),
      ).thenAnswer((_) async => blockedState);
      await provider.initialize();
    }

    test('17/18: waiting, pending and draft use the legacy states', () async {
      await initializeOn(blockedState: false);

      expect(provider.usesBlockedState, isFalse);
      expect(provider.buildStatusDomain('waiting'), [
        ['state', '=', 'waiting'],
      ]);
      expect(provider.buildStatusDomain('pending'), [
        '&',
        ['state', '=', 'pending'],
        ['production_state', '!=', 'draft'],
      ]);
      expect(provider.buildStatusDomain('draft'), [
        '&',
        ['state', '=', 'pending'],
        ['production_state', '=', 'draft'],
      ]);
      expect(provider.buildStatusDomain('ready'), [
        ['state', '=', 'ready'],
      ]);
    });

    // 19/20 have no `waiting`/`pending`; a domain on them matches nothing.
    test('19/20: waiting and pending both map to blocked', () async {
      await initializeOn(blockedState: true);

      expect(provider.usesBlockedState, isTrue);
      const blocked = [
        ['state', '=', 'blocked'],
      ];
      expect(provider.buildStatusDomain('blocked'), blocked);
      expect(provider.buildStatusDomain('waiting'), blocked);
      expect(provider.buildStatusDomain('pending'), blocked);
    });

    test(
      '19/20: draft is any work order of a draft MO, ready excludes them',
      () async {
        await initializeOn(blockedState: true);

        expect(provider.buildStatusDomain('draft'), [
          ['production_state', '=', 'draft'],
        ]);
        expect(provider.buildStatusDomain('ready'), [
          '&',
          ['state', '=', 'ready'],
          ['production_state', '!=', 'draft'],
        ]);
      },
    );

    // Odoo 19's own "To Do" is plain `state = ready`, so a work order of a draft
    // MO is listed there; Odoo 20 left them out. The server's filter decides.
    test('19: ready keeps the work orders of draft MOs', () async {
      when(
        () => service.readyExcludesDraftOrders(),
      ).thenAnswer((_) async => false);
      await initializeOn(blockedState: true);

      expect(provider.buildStatusDomain('ready'), [
        ['state', '=', 'ready'],
      ]);
      expect(provider.buildMultiStatusDomain(['ready', 'progress']), [
        '|',
        ['state', '=', 'ready'],
        ['state', '=', 'progress'],
      ]);
    });

    test('20: ready leaves out the work orders of draft MOs', () async {
      when(
        () => service.readyExcludesDraftOrders(),
      ).thenAnswer((_) async => true);
      await initializeOn(blockedState: true);

      expect(provider.buildStatusDomain('ready'), [
        '&',
        ['state', '=', 'ready'],
        ['production_state', '!=', 'draft'],
      ]);
    });

    test('progress, finished and late are the same on every version', () async {
      for (final blockedState in [false, true]) {
        await initializeOn(blockedState: blockedState);

        expect(provider.buildStatusDomain('progress'), [
          ['state', '=', 'progress'],
        ]);
        expect(provider.buildStatusDomain('finished'), [
          ['state', '=', 'done'],
        ]);
        final late = provider.buildStatusDomain('late');
        expect(late.first, '&');
        expect(late.last, ['state', '=', 'ready']);
        provider.reset();
      }
    });

    test('the selected statuses reach the search as one OR domain', () async {
      await initializeOn(blockedState: true);

      provider.setStatusFilter(['blocked', 'progress']);
      await Future<void>.delayed(Duration.zero);

      final domain =
          verify(
                () => service.fetchWorkOrdersPaginated(
                  page: any(named: 'page'),
                  search: any(named: 'search'),
                  domain: captureAny(named: 'domain'),
                ),
              ).captured.last
              as List;
      expect(domain, [
        '|',
        ['state', '=', 'blocked'],
        ['state', '=', 'progress'],
      ]);
    });

    test(
      'a failed probe keeps the 17/18 states and is retried on the next load',
      () async {
        when(() => service.usesBlockedState()).thenThrow(Exception('offline'));
        await provider.initialize();

        expect(provider.usesBlockedState, isFalse);
        expect(provider.hasError, isFalse);

        when(() => service.usesBlockedState()).thenAnswer((_) async => true);
        await provider.loadWorkOrders();

        expect(provider.usesBlockedState, isTrue);
      },
    );

    test('reset forgets the server version', () async {
      await initializeOn(blockedState: true);

      provider.reset();

      expect(provider.usesBlockedState, isFalse);
      when(() => service.usesBlockedState()).thenAnswer((_) async => false);
      await provider.initialize();
      expect(provider.usesBlockedState, isFalse);
      verify(() => service.usesBlockedState()).called(2);
    });
  });
}
