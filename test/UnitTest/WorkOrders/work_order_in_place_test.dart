import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/work_order.dart';
import 'package:mobo_manufacturing_app/WorkOrders/providers/work_order_provider.dart'
    show WorkOrderProvider;
import 'package:mobo_manufacturing_app/WorkOrders/service/work_order_service.dart';
import 'package:mocktail/mocktail.dart';

class _MockService extends Mock implements WorkOrderService {}

WorkOrder wo(int id, String status, {double realDuration = 0}) => WorkOrder(
  id: id,
  operation: 'Operation $id',
  mo: 'WH/MO/0000$id',
  workCenter: 'Assembly',
  workCenterId: 1,
  product: 'Stool',
  quantity: 1,
  expectedDuration: 30,
  realDuration: realDuration,
  status: status,
);

/// The report: the Work Orders list reordered itself when a work order was
/// started, so the work order just started moved away from where the user was
/// looking while the scroll position stayed.
///
/// Odoo orders work orders by `sequence, leave_id, date_start, id`. Work orders
/// share a sequence (it defaults to the operation's, often all 100), and
/// *Start* sets `leave_id`/`date_start`, so the server answers the same query
/// with the started one in a different place.
void main() {
  late _MockService service;
  late WorkOrderProvider provider;

  PaginatedWorkOrders page(List<WorkOrder> items) => PaginatedWorkOrders(
    items: items,
    totalCount: items.length,
    page: 0,
    itemsPerPage: 40,
  );

  setUp(() {
    service = _MockService();
    provider = WorkOrderProvider(service);
    when(() => service.usesBlockedState()).thenAnswer((_) async => false);
    when(() => service.initializeClient()).thenAnswer((_) async {});
    when(() => service.fetchWorkCenter()).thenAnswer((_) async => []);
    when(() => service.loadLostReason()).thenAnswer((_) async => []);
  });

  /// The list as first loaded: five ready work orders.
  Future<void> loadFive() async {
    when(
      () => service.fetchWorkOrdersPaginated(
        page: any(named: 'page'),
        search: any(named: 'search'),
        domain: any(named: 'domain'),
      ),
    ).thenAnswer(
      (_) async => page([for (var i = 1; i <= 5; i++) wo(i, 'ready')]),
    );
    await provider.loadWorkOrders(reset: true);
  }

  List<int> order() => [for (final w in provider.workOrders) w.id];

  test('starting a work order leaves it exactly where it was', () async {
    await loadFive();
    when(
      () => service.startWorkOrder(4),
    ).thenAnswer((_) async => {'success': true});
    // What the server now says: #4 started and sorts to the top.
    when(() => service.fetchWorkOrdersByIds(any())).thenAnswer(
      (_) async => [
        wo(4, 'progress'),
        wo(1, 'ready'),
        wo(2, 'ready'),
        wo(3, 'ready'),
        wo(5, 'ready'),
      ],
    );

    final started = await provider.startWorkOrder(4, '00:00');

    expect(started, isTrue);
    expect(order(), [1, 2, 3, 4, 5], reason: 'no row moved');
    expect(
      provider.workOrders.firstWhere((w) => w.id == 4).status,
      'progress',
      reason: 'but it shows as started',
    );
  });

  test('it re-reads only the rows on screen, not the whole query', () async {
    await loadFive();
    when(
      () => service.startWorkOrder(2),
    ).thenAnswer((_) async => {'success': true});
    when(
      () => service.fetchWorkOrdersByIds(any()),
    ).thenAnswer((_) async => [for (var i = 1; i <= 5; i++) wo(i, 'ready')]);
    clearInteractions(service);

    await provider.startWorkOrder(2, '00:00');

    verify(() => service.fetchWorkOrdersByIds([1, 2, 3, 4, 5])).called(1);
    verifyNever(
      () => service.fetchWorkOrdersPaginated(
        page: any(named: 'page'),
        search: any(named: 'search'),
        domain: any(named: 'domain'),
      ),
    );
  });

  test('pausing and finishing keep the row in place too', () async {
    await loadFive();
    when(
      () => service.pauseWorkOrder(3),
    ).thenAnswer((_) async => {'success': true});
    when(
      () => service.stopWorkOrder(3),
    ).thenAnswer((_) async => {'success': true});
    when(() => service.fetchWorkOrdersByIds(any())).thenAnswer(
      (_) async => [
        wo(3, 'done'),
        wo(5, 'ready'),
        wo(1, 'ready'),
        wo(2, 'ready'),
        wo(4, 'ready'),
      ],
    );

    await provider.pauseWorkOrder(3);
    expect(order(), [1, 2, 3, 4, 5]);

    await provider.finishWorkOrder(3);
    expect(order(), [1, 2, 3, 4, 5]);
    expect(provider.workOrders[2].status, 'done');
  });

  test(
    'finishing one still shows the next work order becoming ready',
    () async {
      when(
        () => service.fetchWorkOrdersPaginated(
          page: any(named: 'page'),
          search: any(named: 'search'),
          domain: any(named: 'domain'),
        ),
      ).thenAnswer((_) async => page([wo(1, 'progress'), wo(2, 'blocked')]));
      await provider.loadWorkOrders(reset: true);
      when(
        () => service.stopWorkOrder(1),
      ).thenAnswer((_) async => {'success': true});
      when(
        () => service.fetchWorkOrdersByIds(any()),
      ).thenAnswer((_) async => [wo(1, 'done'), wo(2, 'ready')]);

      await provider.finishWorkOrder(1);

      expect(
        [for (final w in provider.workOrders) w.status],
        ['done', 'ready'],
      );
    },
  );

  test('a failed refresh keeps the list as it was', () async {
    await loadFive();
    when(
      () => service.startWorkOrder(1),
    ).thenAnswer((_) async => {'success': true});
    when(
      () => service.fetchWorkOrdersByIds(any()),
    ).thenThrow(Exception('offline'));

    final started = await provider.startWorkOrder(1, '00:00');

    expect(started, isTrue, reason: 'the start itself worked');
    expect(order(), [1, 2, 3, 4, 5]);
  });

  test('a refused start changes nothing', () async {
    await loadFive();
    when(
      () => service.startWorkOrder(1),
    ).thenAnswer((_) async => {'success': false, 'error': 'Blocked'});

    final started = await provider.startWorkOrder(1, '00:00');

    expect(started, isFalse);
    verifyNever(() => service.fetchWorkOrdersByIds(any()));
    expect(order(), [1, 2, 3, 4, 5]);
  });
}
