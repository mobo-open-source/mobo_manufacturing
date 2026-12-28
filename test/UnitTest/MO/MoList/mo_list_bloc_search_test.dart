import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_state.dart';
import 'package:mobo_manufacturing_app/MO/services/manufacturing_order_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockService extends Mock implements ManufacturingOrderService {}

/// The MO list page is disposed on every tab switch while its bloc lives on, so
/// the bloc has to remember the search the list is filtered by for the page to
/// put it back in the search box.
void main() {
  late _MockService service;
  late MOListBloc bloc;
  late Completer<int> countGate;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = _MockService();
    countGate = Completer<int>();

    when(() => service.initializeClient()).thenAnswer((_) async {});
    when(
      () => service.fetchManufacturingOrdersCount(
        any(),
        any(),
        searchTerm: any(named: 'searchTerm'),
        selectedFilters: any(named: 'selectedFilters'),
      ),
    ).thenAnswer((_) => countGate.future);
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

  tearDown(() async {
    if (!countGate.isCompleted) countGate.complete(0);
    await bloc.close();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  test('starts with no search', () {
    expect(bloc.searchTerm, isEmpty);
  });

  test('knows the search while its results are still loading', () async {
    // The count request is held open, so the bloc stays in `MOListLoading` —
    // which is where it sits between keystrokes, and where a tab switch would
    // otherwise catch it.
    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await settle();

    expect(bloc.state, isA<MOListLoading>());
    expect(bloc.searchTerm, 'drawer');
  });

  test('keeps the search once the results arrive', () async {
    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await settle();
    countGate.complete(1);
    await settle();

    expect(bloc.state, isA<MOListLoaded>());
    expect(bloc.searchTerm, 'drawer');
  });

  test('follows the latest search, including a cleared one', () async {
    countGate.complete(0);

    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await settle();
    expect(bloc.searchTerm, 'drawer');

    bloc.add(const FetchMOList(searchTerm: 'stool'));
    await settle();
    expect(bloc.searchTerm, 'stool');

    bloc.add(const FetchMOList(searchTerm: ''));
    await settle();
    expect(bloc.searchTerm, isEmpty);
  });

  test('a reload that names no search keeps it', () async {
    countGate.complete(0);
    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await settle();

    bloc.add(const FetchMOList());
    await settle();

    expect(bloc.searchTerm, 'drawer');
  });

  test('keeps the search while paging through its results', () async {
    countGate.complete(120);

    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await settle();
    bloc.add(const FetchMOList(page: 1, searchTerm: 'drawer'));
    await settle();

    expect(bloc.searchTerm, 'drawer');
  });

  test('forgets the search when the account changes', () async {
    countGate.complete(1);
    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await settle();

    bloc.add(const ResetMOList());
    await settle();

    expect(bloc.state, isA<MOListInitial>());
    expect(bloc.searchTerm, isEmpty);
  });

  test('applying a group-by or filter keeps the search', () async {
    countGate.complete(0);
    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await settle();

    bloc.add(
      const ApplyFiltersAndGroupBy(filters: ['confirmed'], groupBy: 'status'),
    );
    await settle();

    expect(bloc.searchTerm, 'drawer');
    verify(
      () => service.fetchManufacturingOrders(
        0,
        any(),
        searchTerm: 'drawer',
        selectedFilters: ['confirmed'],
      ),
    ).called(1);
    expect((bloc.state as MOListLoaded).selectedGroupBy, 'status');
  });

  test('clearing the filters drops the search with them', () async {
    countGate.complete(0);
    bloc.add(const FetchMOList(searchTerm: 'drawer'));
    await settle();

    bloc.add(const ClearFilters());
    await settle();

    expect(bloc.searchTerm, isEmpty);
  });
}
