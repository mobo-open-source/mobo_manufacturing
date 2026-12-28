import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/work_center.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/lost_wo_reason.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/work_order.dart';
import 'package:mobo_manufacturing_app/WorkOrders/pages/work_order_list_page.dart';
import 'package:mobo_manufacturing_app/WorkOrders/providers/work_order_provider.dart'
    hide PaginatedWorkOrders;
import 'package:mobo_manufacturing_app/WorkOrders/service/work_order_service.dart';
import 'package:mobo_manufacturing_app/WorkOrders/widget/work_order_list_shimmer.dart';
import 'package:mobo_manufacturing_app/WorkOrders/widget/work_order_list_tile.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

import '../BoM/bom_harness.dart';

class _MockService extends Mock implements WorkOrderService {}

WorkOrder _workOrder(int id, String name) => WorkOrder(
  id: id,
  operation: name,
  mo: 'WH/MO/0000$id',
  workCenter: 'Assembly',
  workCenterId: 1,
  product: 'Drawer',
  quantity: 5,
  expectedDuration: 60.0,
  realDuration: 0.0,
  status: 'ready',
);

PaginatedWorkOrders _page(List<WorkOrder> items) => PaginatedWorkOrders(
  items: items,
  totalCount: items.length,
  page: 0,
  itemsPerPage: WorkOrderService.itemsPerPage,
);

/// The placeholder has to be on screen whenever the list waits on the server,
/// and the rows have to take its place when the answer arrives.
void main() {
  late _MockService service;
  late WorkOrderProvider provider;

  /// Each request to the server waits here until the test lets it through.
  late List<Completer<PaginatedWorkOrders>> requests;

  setUp(() {
    service = _MockService();
    provider = WorkOrderProvider(service);
    requests = [];

    when(() => service.initializeClient()).thenAnswer((_) async {});
    when(() => service.usesBlockedState()).thenAnswer((_) async => true);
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
    ).thenAnswer((_) {
      final request = Completer<PaginatedWorkOrders>();
      requests.add(request);
      return request.future;
    });
    when(
      () => service.fetchWorkOrdersByIds(any()),
    ).thenAnswer((_) async => <WorkOrder>[]);
  });

  Future<void> answer(
    WidgetTester? tester, [
    List<WorkOrder> rows = const [],
  ]) async {
    requests.last.complete(_page(rows));
    if (tester != null) {
      await tester.pump();
      await settle(tester);
    }
  }

  group('what the provider reports while it waits', () {
    test('a load shows the placeholder until it is answered', () async {
      final loading = provider.loadWorkOrders();
      await pumpEventQueue();
      expect(provider.isPaginationLoading, isTrue);

      requests.single.complete(_page([_workOrder(1, 'Cut')]));
      await loading;

      expect(provider.isPaginationLoading, isFalse);
      expect(provider.workOrders, hasLength(1));
    });

    test('a silent load keeps the rows and shows no placeholder', () async {
      final first = provider.loadWorkOrders();
      await pumpEventQueue();
      requests.single.complete(_page([_workOrder(1, 'Cut')]));
      await first;

      final refresh = provider.loadWorkOrders(silent: true);
      await pumpEventQueue();

      expect(provider.isPaginationLoading, isFalse);
      expect(provider.workOrders, hasLength(1));

      requests.last.complete(_page([_workOrder(1, 'Cut')]));
      await refresh;
    });

    test('Retry after a failure drops the error at once', () async {
      final failing = provider.initialize();
      await pumpEventQueue();
      requests.single.completeError(StateError('boom'));
      await failing;
      expect(provider.hasError, isTrue);

      final retry = provider.initialize();

      // Before the first request of the retry has come back.
      expect(provider.hasError, isFalse);
      expect(provider.isLoading, isTrue);

      await pumpEventQueue();
      requests.last.complete(_page([_workOrder(1, 'Cut')]));
      await retry;
      expect(provider.hasError, isFalse);
      expect(provider.workOrders, hasLength(1));
    });

    test(
      'a slow answer for an old search cannot replace the newer one',
      () async {
        provider.setSearchText('ab');
        await pumpEventQueue();
        provider.setSearchText('abc');
        await pumpEventQueue();
        expect(requests, hasLength(2));

        requests[1].complete(_page([_workOrder(2, 'Newer')]));
        await pumpEventQueue();
        requests[0].complete(_page([_workOrder(1, 'Older')]));
        await pumpEventQueue();

        expect(provider.workOrders.map((order) => order.operation), ['Newer']);
        expect(provider.isPaginationLoading, isFalse);
      },
    );
  });

  group('clearing the filters', () {
    test('drops the filtered rows and fetches the full list', () async {
      final init = provider.initialize();
      await pumpEventQueue();
      requests.last.complete(_page([_workOrder(1, 'Cut')]));
      await init;

      // A dashboard card narrowed the list.
      provider.setWorkCenterFilter(4);
      final filtered = provider.loadWorkOrders();
      await pumpEventQueue();
      requests.last.complete(_page([_workOrder(2, 'Drill')]));
      await filtered;
      expect(provider.workOrders.single.operation, 'Drill');

      // Its screen closes.
      provider.clearFilters();

      // The filtered row is gone at once and the placeholder is up, so the
      // tab never paints it with no filter on.
      expect(provider.workOrders, isEmpty);
      expect(provider.isPaginationLoading, isTrue);
      expect(provider.hasFiltersApplied, isFalse);

      await pumpEventQueue();
      requests.last.complete(
        _page([_workOrder(1, 'Cut'), _workOrder(2, 'Drill')]),
      );
      await pumpEventQueue();
      expect(provider.workOrders, hasLength(2));
      expect(provider.isPaginationLoading, isFalse);
    });

    test('does not refetch when no filter was applied', () async {
      final init = provider.initialize();
      await pumpEventQueue();
      requests.last.complete(_page([_workOrder(1, 'Cut')]));
      await init;
      final before = requests.length;

      provider.clearFilters();
      await pumpEventQueue();

      expect(requests, hasLength(before));
      expect(provider.workOrders, hasLength(1));
    });
  });

  group('the statuses a link asks for', () {
    test('become Odoo 19\'s default (ready, in progress, blocked)', () async {
      // The server of these tests has the blocked state (19+).
      provider.setStatusFilter(['ready', 'progress', 'pending', 'waiting']);
      await pumpEventQueue();
      requests.last.complete(_page([_workOrder(1, 'Cut')]));
      await pumpEventQueue();

      expect(provider.selectedStatuses, ['ready', 'progress', 'blocked']);
    });

    test('stay Odoo 17/18\'s default on a server without it', () async {
      when(() => service.usesBlockedState()).thenAnswer((_) async => false);

      provider.setStatusFilter(['ready', 'progress', 'pending', 'waiting']);
      await pumpEventQueue();
      requests.last.complete(_page([_workOrder(1, 'Cut')]));
      await pumpEventQueue();

      expect(provider.selectedStatuses, [
        'ready',
        'progress',
        'pending',
        'waiting',
      ]);
    });

    test('a filter picked in the sheet is left as it is', () async {
      provider.setStatusFilter(['ready', 'blocked']);
      await pumpEventQueue();
      requests.last.complete(_page([_workOrder(1, 'Cut')]));
      await pumpEventQueue();

      expect(provider.selectedStatuses, ['ready', 'blocked']);
    });
  });

  group('the shimmer', () {
    test('fills the screen, however tall it is', () {
      const step = WorkOrderListShimmer.cardHeight + 16;
      expect(WorkOrderListShimmer.blocksFor(600), (600 / step).ceil());
      expect(WorkOrderListShimmer.blocksFor(1400), (1400 / step).ceil());
      expect(WorkOrderListShimmer.blocksFor(0), 1);
      expect(WorkOrderListShimmer.blocksFor(double.infinity), 5);
    });
  });

  group('the list screen', () {
    Future<void> open(WidgetTester tester) async {
      usePhoneScreen(tester, height: 2400);
      await tester.pumpWidget(
        ChangeNotifierProvider<WorkOrderProvider>.value(
          value: provider,
          // The default test font is far wider than the app's: scaled down so
          // the cards fit the phone width as they do on a device.
          child: bomApp(
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(0.7)),
                child: const WorkOrderListPage(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('shows blocks on the first load, then the rows', (
      tester,
    ) async {
      await open(tester);
      await settle(tester);

      expect(find.byType(WorkOrderListShimmer), findsOneWidget);
      expect(find.byType(WorkOrderListTile), findsNothing);

      await answer(tester, [_workOrder(1, 'Cut'), _workOrder(2, 'Paint')]);

      expect(find.byType(WorkOrderListShimmer), findsNothing);
      expect(find.byType(WorkOrderListTile), findsNWidgets(2));
    });

    testWidgets('shows blocks again for a search, a filter and a page turn', (
      tester,
    ) async {
      await open(tester);
      await settle(tester);
      await answer(tester, [_workOrder(1, 'Cut')]);
      expect(find.byType(WorkOrderListShimmer), findsNothing);

      provider.setSearchText('cut');
      await tester.pump();
      expect(find.byType(WorkOrderListShimmer), findsOneWidget);
      await answer(tester, [_workOrder(1, 'Cut')]);
      expect(find.byType(WorkOrderListShimmer), findsNothing);

      provider.applyFilters(
        statuses: const ['ready'],
        workCenterIds: const [],
        groupBy: null,
      );
      await tester.pump();
      expect(find.byType(WorkOrderListShimmer), findsOneWidget);
      await answer(tester, [_workOrder(1, 'Cut')]);
      expect(find.byType(WorkOrderListShimmer), findsNothing);

      provider.applyFilters(
        statuses: const ['ready'],
        workCenterIds: const [],
        groupBy: 'workcenter_id',
      );
      await tester.pump();
      expect(find.byType(WorkOrderListShimmer), findsOneWidget);
      await answer(tester, [_workOrder(1, 'Cut')]);
      expect(find.byType(WorkOrderListShimmer), findsNothing);
    });

    testWidgets('shows blocks when the filters are cleared', (tester) async {
      await open(tester);
      await settle(tester);
      await answer(tester, [_workOrder(1, 'Cut')]);

      provider.clearAll();
      await tester.pump();
      expect(find.byType(WorkOrderListShimmer), findsOneWidget);

      await answer(tester, [_workOrder(1, 'Cut')]);
      expect(find.byType(WorkOrderListShimmer), findsNothing);
    });

    testWidgets('pulling down keeps the rows on screen', (tester) async {
      await open(tester);
      await settle(tester);
      await answer(tester, [_workOrder(1, 'Cut')]);

      await tester.fling(
        find.byType(WorkOrderListTile),
        const Offset(0, 400),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(requests, hasLength(2));
      expect(find.byType(WorkOrderListShimmer), findsNothing);
      expect(find.byType(WorkOrderListTile), findsOneWidget);

      await answer(tester, [_workOrder(1, 'Cut')]);
    });

    testWidgets('Retry swaps the error for blocks straight away', (
      tester,
    ) async {
      await open(tester);
      await settle(tester);
      requests.last.completeError(StateError('boom'));
      await tester.pump();
      await settle(tester);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();

      expect(find.text('Retry'), findsNothing);
      expect(find.byType(WorkOrderListShimmer), findsOneWidget);

      await tester.pump();
      await answer(tester, [_workOrder(1, 'Cut')]);
      expect(find.byType(WorkOrderListTile), findsOneWidget);
    });
  });
}
