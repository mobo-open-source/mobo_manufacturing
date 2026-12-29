import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/work_center.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/lost_wo_reason.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/work_order.dart';
import 'package:mobo_manufacturing_app/WorkOrders/service/work_order_filters.dart';
import 'package:mobo_manufacturing_app/WorkOrders/providers/work_order_provider.dart'
    hide PaginatedWorkOrders;
import 'package:mobo_manufacturing_app/WorkOrders/service/work_order_service.dart';
import 'package:mocktail/mocktail.dart';

class _MockService extends Mock implements WorkOrderService {}

/// The Work Center choice of the Work Orders filter sheet.
void main() {
  late _MockService service;
  late WorkOrderProvider provider;
  late List<List<dynamic>> domains;

  setUp(() {
    service = _MockService();
    provider = WorkOrderProvider(service);
    domains = [];

    when(() => service.initializeClient()).thenAnswer((_) async {});
    when(() => service.usesBlockedState()).thenAnswer((_) async => true);
    when(() => service.fetchWorkCenter()).thenAnswer(
      (_) async => [
        WorkCenter(id: 1, name: 'Assembly'),
        WorkCenter(id: 2, name: 'Paint'),
      ],
    );
    when(
      () => service.loadLostReason(),
    ).thenAnswer((_) async => <LostWoReason>[]);
    when(
      () => service.fetchWorkOrdersPaginated(
        page: any(named: 'page'),
        search: any(named: 'search'),
        domain: any(named: 'domain'),
      ),
    ).thenAnswer((invocation) async {
      domains.add(invocation.namedArguments[#domain] as List<dynamic>);
      return PaginatedWorkOrders(
        items: <WorkOrder>[],
        totalCount: 0,
        page: 0,
        itemsPerPage: WorkOrderService.itemsPerPage,
      );
    });
  });

  group('what the list asks Odoo for', () {
    test('one work center is an equality', () async {
      provider.setFilters(statuses: const [], workCenterIds: const [2]);
      await pumpEventQueue();

      expect(domains.last, [
        ['workcenter_id', '=', 2],
      ]);
    });

    test('several work centers are alternatives', () async {
      provider.setFilters(statuses: const [], workCenterIds: const [1, 2]);
      await pumpEventQueue();

      expect(domains.last, [
        [
          'workcenter_id',
          'in',
          [1, 2],
        ],
      ]);
    });

    test('a work center and a status narrow the list together', () async {
      provider.setFilters(
        statuses: const ['progress'],
        workCenterIds: const [1],
      );
      await pumpEventQueue();

      expect(domains.last, [
        ['state', '=', 'progress'],
        ['workcenter_id', '=', 1],
      ]);
    });

    test('no work center is no condition on it', () async {
      provider.setFilters(statuses: const ['ready'], workCenterIds: const []);
      await pumpEventQueue();

      expect(
        domains.last.any(
          (term) => term is List && term.first == 'workcenter_id',
        ),
        isFalse,
      );
    });

    test('the sheet applies both in one reload, from the first page', () async {
      provider.setFilters(statuses: const ['ready'], workCenterIds: const [1]);
      await pumpEventQueue();

      expect(domains, hasLength(1));
      expect(provider.currentPage, 0);
      expect(provider.selectedStatuses, ['ready']);
      expect(provider.selectedWorkCenterIds, [1]);
    });
  });

  group('the filter state', () {
    test('the single work center the dashboard sets is a list of one', () {
      provider.setWorkCenterFilter(4);
      expect(provider.selectedWorkCenterIds, [4]);

      provider.setWorkCenterFilter(null);
      expect(provider.selectedWorkCenterIds, isEmpty);
    });

    test('the list cannot be changed from outside', () {
      provider.setWorkCenterFilter(4);

      expect(
        () => provider.selectedWorkCenterIds.add(9),
        throwsUnsupportedError,
      );
    });

    test('a work center counts as a filter being applied', () {
      expect(provider.hasFiltersApplied, isFalse);

      provider.setWorkCenterFilter(4);
      expect(provider.hasFiltersApplied, isTrue);
    });

    test('clearing and resetting forget it', () {
      provider.setWorkCenterFilter(4);
      provider.clearFilters();
      expect(provider.selectedWorkCenterIds, isEmpty);

      provider.setWorkCenterFilter(4);
      provider.reset();
      expect(provider.selectedWorkCenterIds, isEmpty);
    });
  });

  group('the choices in the sheet', () {
    test('a chip for each work center, by name', () {
      expect(
        workCenterFilterChoices([
          WorkCenter(id: 1, name: 'Assembly'),
          WorkCenter(id: 2, name: 'Paint'),
        ]),
        {'Assembly': 'wc:1', 'Paint': 'wc:2'},
      );
    });

    test('two centers with one name stay apart, by their id', () {
      expect(
        workCenterFilterChoices([
          WorkCenter(id: 1, name: 'Bench'),
          WorkCenter(id: 2, name: 'Bench'),
          WorkCenter(id: 3, name: 'Paint'),
        ]),
        {'Bench (#1)': 'wc:1', 'Bench (#2)': 'wc:2', 'Paint': 'wc:3'},
      );
    });

    test('what is applied is shown as selected, statuses and centers', () {
      provider.setFilters(statuses: const ['ready'], workCenterIds: const [2]);

      expect(
        appliedWorkOrderChoices(
          statuses: provider.selectedStatuses,
          workCenterIds: provider.selectedWorkCenterIds,
        ),
        ['ready', 'wc:2'],
      );
    });
  });

  group('applying and clearing from the filter sheet', () {
    test('applying keeps the search and reloads once', () async {
      provider.setSearchText('drawer');
      await pumpEventQueue();
      domains.clear();

      provider.applyFilters(
        statuses: const ['ready'],
        workCenterIds: const [2],
        groupBy: 'workcenter',
      );
      await pumpEventQueue();

      expect(provider.searchText, 'drawer');
      expect(provider.selectedStatuses, ['ready']);
      expect(provider.selectedWorkCenterIds, [2]);
      expect(provider.groupBy, 'workcenter');
      expect(domains, hasLength(1));
    });

    test('applying with nothing selected removes the previous ones', () async {
      provider.applyFilters(
        statuses: const ['ready'],
        workCenterIds: const [2],
        groupBy: 'workcenter',
      );
      await pumpEventQueue();

      provider.applyFilters(
        statuses: const [],
        workCenterIds: const [],
        groupBy: null,
      );
      await pumpEventQueue();

      expect(provider.hasFiltersApplied, isFalse);
      expect(provider.groupBy, isNull);
    });

    test(
      'clearing drops the search, filters and grouping, reloading once',
      () async {
        provider.setSearchText('drawer');
        provider.applyFilters(
          statuses: const ['ready'],
          workCenterIds: const [2],
          groupBy: 'workcenter',
        );
        await pumpEventQueue();
        domains.clear();

        provider.clearAll();
        await pumpEventQueue();

        expect(provider.searchText, isEmpty);
        expect(provider.hasFiltersApplied, isFalse);
        expect(provider.groupBy, isNull);
        expect(domains, hasLength(1));
        expect(domains.single, isEmpty);
      },
    );
  });
}
