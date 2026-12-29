import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Scrap/bloc/scrap_bloc.dart';
import 'package:mobo_manufacturing_app/Scrap/bloc/scrap_event.dart';
import 'package:mobo_manufacturing_app/Scrap/bloc/scrap_state.dart';
import 'package:mobo_manufacturing_app/Scrap/model/scrap.dart';
import 'package:mobo_manufacturing_app/Scrap/service/scrap_service.dart';
import 'package:mocktail/mocktail.dart';

class _MockService extends Mock implements ScrapService {}

/// The bloc owns what the list is narrowed by — search, status filters and
/// grouping — so none of them is lost when another one changes.
void main() {
  late _MockService service;
  late ScrapBloc bloc;

  setUp(() {
    service = _MockService();
    when(() => service.initializeClient()).thenAnswer((_) async {});
    when(
      () => service.loadScrap(
        page: any(named: 'page'),
        search: any(named: 'search'),
        productId: any(named: 'productId'),
        date: any(named: 'date'),
        filter: any(named: 'filter'),
        group: any(named: 'group'),
      ),
    ).thenAnswer((_) async => (<ScrapItem>[], 0));
    bloc = ScrapBloc(serviceFactory: () => service);
  });

  tearDown(() => bloc.close());

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  ScrapLoaded loaded() => bloc.state as ScrapLoaded;

  test('typing a search keeps the status filter and grouping', () async {
    bloc.add(
      const ApplyScrapFiltersAndGroup(
        statusFilters: ['done'],
        groupBy: 'product',
      ),
    );
    await settle();

    bloc.add(const LoadScrapItems(page: 0, search: 'drawer'));
    await settle();

    expect(loaded().search, 'drawer');
    expect(loaded().statusFilters, ['done']);
    expect(loaded().groupBy, 'product');
    verify(
      () => service.loadScrap(
        page: 0,
        search: 'drawer',
        filter: ['done'],
        group: 'product',
      ),
    ).called(1);
  });

  test('applying a filter or grouping keeps the search', () async {
    bloc.add(const LoadScrapItems(page: 0, search: 'drawer'));
    await settle();

    bloc.add(
      const ApplyScrapFiltersAndGroup(
        statusFilters: ['draft'],
        groupBy: 'location',
      ),
    );
    await settle();

    expect(loaded().search, 'drawer');
    expect(loaded().statusFilters, ['draft']);
    expect(loaded().groupBy, 'location');
  });

  test('applying with nothing selected removes the previous ones', () async {
    bloc.add(
      const ApplyScrapFiltersAndGroup(
        statusFilters: ['done'],
        groupBy: 'product',
      ),
    );
    await settle();

    bloc.add(const ApplyScrapFiltersAndGroup(statusFilters: []));
    await settle();

    expect(loaded().statusFilters, isEmpty);
    expect(loaded().groupBy, isNull);
  });

  test('turning a page keeps the search, filters and grouping', () async {
    bloc.add(const LoadScrapItems(page: 0, search: 'drawer'));
    bloc.add(
      const ApplyScrapFiltersAndGroup(
        statusFilters: ['done'],
        groupBy: 'product',
      ),
    );
    await settle();

    bloc.add(const LoadScrapItems(page: 1));
    await settle();

    expect(loaded().currentPage, 1);
    expect(loaded().search, 'drawer');
    expect(loaded().statusFilters, ['done']);
    expect(loaded().groupBy, 'product');
  });

  test('clearing drops the search, filters and grouping', () async {
    bloc.add(const LoadScrapItems(page: 0, search: 'drawer'));
    bloc.add(
      const ApplyScrapFiltersAndGroup(
        statusFilters: ['done'],
        groupBy: 'product',
      ),
    );
    await settle();

    bloc.add(const ClearScrapFilters());
    await settle();

    expect(loaded().search, isNull);
    expect(loaded().statusFilters, isEmpty);
    expect(loaded().groupBy, isNull);
  });

  test(
    'a refresh keeps the page and everything the list is narrowed by',
    () async {
      bloc.add(const LoadScrapItems(page: 0, search: 'drawer'));
      await settle();
      bloc.add(const LoadScrapItems(page: 2));
      await settle();

      bloc.add(const RefreshScrap());
      await settle();

      expect(loaded().currentPage, 2);
      expect(loaded().search, 'drawer');
    },
  );
}
