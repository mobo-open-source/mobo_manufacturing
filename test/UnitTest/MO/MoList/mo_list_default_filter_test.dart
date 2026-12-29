import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_state.dart';
import 'package:mobo_manufacturing_app/MO/services/manufacturing_order_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockService extends Mock implements ManufacturingOrderService {}

/// Odoo opens the Manufacturing Orders list with *To Do* on
/// (`search_default_todo`), so the first count and the first page are those of
/// To Do — and the screen shows it as an applied filter.
void main() {
  late _MockService service;
  late MOListBloc bloc;

  /// The filters every request was made with, in order.
  final countedWith = <List<String>>[];
  final fetchedWith = <List<String>>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = _MockService();
    countedWith.clear();
    fetchedWith.clear();

    when(() => service.initializeClient()).thenAnswer((_) async {});
    when(
      () => service.fetchManufacturingOrdersCount(
        any(),
        any(),
        searchTerm: any(named: 'searchTerm'),
        selectedFilters: any(named: 'selectedFilters'),
      ),
    ).thenAnswer((invocation) async {
      countedWith.add(
        List<String>.of(
          invocation.namedArguments[#selectedFilters] as List<String>,
        ),
      );
      return 6;
    });
    when(
      () => service.fetchManufacturingOrders(
        any(),
        any(),
        searchTerm: any(named: 'searchTerm'),
        selectedFilters: any(named: 'selectedFilters'),
      ),
    ).thenAnswer((invocation) async {
      fetchedWith.add(
        List<String>.of(
          invocation.namedArguments[#selectedFilters] as List<String>,
        ),
      );
      return <Map<String, dynamic>>[];
    });

    bloc = MOListBloc(service);
  });

  tearDown(() => bloc.close());

  Future<MOListLoaded> loaded() async =>
      await bloc.stream.firstWhere((s) => s is MOListLoaded) as MOListLoaded;

  test('the first load is filtered by To Do, count and page alike', () async {
    bloc.add(const FetchMOList(page: 0));
    final state = await loaded();

    expect(state.selectedFilters, ['to_do']);
    expect(countedWith.single, ['to_do']);
    expect(fetchedWith.single, ['to_do']);
    expect(state.totalCount, 6);
  });

  test('a page turn or a refresh keeps it', () async {
    bloc.add(const FetchMOList(page: 0));
    await loaded();

    bloc.add(const FetchMOList(page: 1));
    final next = await bloc.stream.firstWhere(
      (s) => s is MOListLoaded && s.currentPage == 1,
    );

    expect((next as MOListLoaded).selectedFilters, ['to_do']);
  });

  test('"Clear All" really shows everything, and it stays so', () async {
    bloc.add(const FetchMOList(page: 0));
    await loaded();

    bloc.add(const ClearFilters());
    final cleared = await bloc.stream.firstWhere(
      (s) => s is MOListLoaded && s.selectedFilters.isEmpty,
    );
    expect((cleared as MOListLoaded).selectedFilters, isEmpty);

    // Another load — the page opening again after a tab switch — does not put
    // the default back over the user's choice.
    bloc.add(const FetchMOList(page: 0));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(countedWith.last, isEmpty);
  });

  test('a choice from the sheet replaces it', () async {
    bloc.add(const FetchMOList(page: 0));
    await loaded();

    bloc.add(const ApplyFiltersAndGroupBy(filters: ['draft']));
    final applied = await bloc.stream.firstWhere(
      (s) => s is MOListLoaded && s.selectedFilters.contains('draft'),
    );

    expect((applied as MOListLoaded).selectedFilters, ['draft']);
  });

  test('restoring the default puts To Do back and drops the rest', () async {
    bloc.add(const FetchMOList(page: 0));
    await loaded();
    bloc.add(
      const ApplyFiltersAndGroupBy(filters: ['progress'], groupBy: 'product'),
    );
    await bloc.stream.firstWhere(
      (s) => s is MOListLoaded && s.selectedFilters.contains('progress'),
    );

    bloc.add(const RestoreDefaultFilters());
    final restored = await bloc.stream.firstWhere(
      (s) => s is MOListLoaded && s.selectedFilters.contains('to_do'),
    );

    expect((restored as MOListLoaded).selectedFilters, ['to_do']);
    expect(restored.selectedGroupBy, isNull);
  });

  test('another account starts on To Do again', () async {
    bloc.add(const FetchMOList(page: 0));
    await loaded();
    bloc.add(const ClearFilters());
    await bloc.stream.firstWhere(
      (s) => s is MOListLoaded && s.selectedFilters.isEmpty,
    );

    bloc.add(const ResetMOList());
    await bloc.stream.firstWhere((s) => s is MOListInitial);
    bloc.add(const FetchMOList(page: 0));
    final state = await loaded();

    expect(state.selectedFilters, ['to_do']);
  });
}
