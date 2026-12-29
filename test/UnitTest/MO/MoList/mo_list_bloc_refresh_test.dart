import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_state.dart';
import 'package:mobo_manufacturing_app/MO/services/manufacturing_order_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockService extends Mock implements ManufacturingOrderService {}

/// Opening an order from the list and coming back reloads the list. The reload
/// names no filters of its own, so it must keep the ones that were on.
void main() {
  late _MockService service;
  late MOListBloc bloc;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = _MockService();

    when(() => service.initializeClient()).thenAnswer((_) async {});
    when(
      () => service.fetchManufacturingOrdersCount(
        any(),
        any(),
        searchTerm: any(named: 'searchTerm'),
        selectedFilters: any(named: 'selectedFilters'),
      ),
    ).thenAnswer((_) async => 3);
    when(
      () => service.fetchManufacturingOrders(
        any(),
        any(),
        searchTerm: any(named: 'searchTerm'),
        selectedFilters: any(named: 'selectedFilters'),
      ),
    ).thenAnswer((_) async => <Map<String, dynamic>>[]);

    bloc = MOListBloc(service);
  });

  tearDown(() => bloc.close());

  Future<MOListLoaded> loaded() => bloc.stream
      .firstWhere((state) => state is MOListLoaded)
      .then((state) => state as MOListLoaded);

  test('a reload that names no filters keeps the active ones', () async {
    // The list is on screen before filters are applied to it.
    bloc.add(const FetchMOList());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    bloc.add(
      const ApplyFiltersAndGroupBy(
        filters: ['confirmed'],
        groupBy: 'state',
        startDateUnit: 'month',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(bloc.state, isA<MOListLoaded>());

    // What the page does when an order it opened is closed.
    final done = loaded();
    bloc.add(const FetchMOList());
    final after = await done;

    expect(after.selectedFilters, ['confirmed']);
    expect(after.selectedGroupBy, 'state');
    expect(after.selectedStartDateUnit, 'month');
    // And the server was asked for those very filters.
    verify(
      () => service.fetchManufacturingOrders(
        0,
        any(),
        searchTerm: any(named: 'searchTerm'),
        selectedFilters: ['confirmed'],
      ),
    ).called(greaterThanOrEqualTo(2));
  });

  test('clearing the filters still clears them', () async {
    bloc.add(const ApplyFiltersAndGroupBy(filters: ['confirmed']));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    bloc.add(const ClearFilters());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final state = bloc.state;
    expect(state, isA<MOListLoaded>());
    expect((state as MOListLoaded).selectedFilters, isEmpty);
    expect(state.selectedGroupBy, isNull);
  });

  test('clearing also drops the group-by and date unit that were on', () async {
    bloc.add(
      const ApplyFiltersAndGroupBy(
        filters: ['confirmed'],
        groupBy: 'status',
        startDateUnit: 'month',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((bloc.state as MOListLoaded).selectedGroupBy, 'status');

    bloc.add(const ClearFilters());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final state = bloc.state as MOListLoaded;
    expect(state.selectedFilters, isEmpty);
    expect(state.selectedGroupBy, isNull);
    expect(state.groupedMos, isEmpty);
    expect(state.selectedStartDateUnit, isNull);
  });

  test('applying with no group-by removes the previous grouping', () async {
    bloc.add(
      const ApplyFiltersAndGroupBy(filters: ['confirmed'], groupBy: 'status'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    bloc.add(const ApplyFiltersAndGroupBy(filters: ['confirmed']));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect((bloc.state as MOListLoaded).selectedGroupBy, isNull);
  });

  test('searching keeps the filters and grouping that were applied', () async {
    bloc.add(
      const ApplyFiltersAndGroupBy(filters: ['confirmed'], groupBy: 'status'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final state = bloc.state as MOListLoaded;
    expect(state.selectedFilters, ['confirmed']);
    expect(state.selectedGroupBy, 'status');
    expect(bloc.searchTerm, 'drawer');
  });
}
