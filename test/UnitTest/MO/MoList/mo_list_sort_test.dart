import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_state.dart';
import 'package:mobo_manufacturing_app/MO/services/manufacturing_order_service.dart';
import 'package:mobo_manufacturing_app/MO/services/mo_filters.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockService extends Mock implements ManufacturingOrderService {}

/// The list opens in Odoo's own order; the latest orders are one choice away.
void main() {
  late _MockService service;
  late MOListBloc bloc;
  final orders = <String?>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = _MockService();
    orders.clear();
    when(() => service.initializeClient()).thenAnswer((_) async {});
    when(
      () => service.fetchManufacturingOrdersCount(
        any(),
        any(),
        searchTerm: any(named: 'searchTerm'),
        selectedFilters: any(named: 'selectedFilters'),
      ),
    ).thenAnswer((_) async => 0);
    when(
      () => service.fetchManufacturingOrders(
        any(),
        any(),
        searchTerm: any(named: 'searchTerm'),
        selectedFilters: any(named: 'selectedFilters'),
        order: any(named: 'order'),
      ),
    ).thenAnswer((invocation) async {
      orders.add(invocation.namedArguments[#order] as String?);
      return <Map<String, dynamic>>[];
    });
    bloc = MOListBloc(service);
  });

  tearDown(() => bloc.close());

  Future<void> loaded() => bloc.stream.firstWhere((s) => s is MOListLoaded);

  test('the first load leaves the order to Odoo', () async {
    bloc.add(const FetchMOList(page: 0));
    await loaded();

    expect(orders.single, isNull);
    expect(bloc.order, isEmpty);
  });

  test(
    'a chosen order reaches the server and stays for the next pages',
    () async {
      final latest = manufacturingOrderSorts['Latest created first']!;

      bloc.add(SortMOList(latest));
      await loaded();
      bloc.add(const FetchMOList(page: 1));
      await bloc.stream.firstWhere(
        (s) => s is MOListLoaded && s.currentPage == 1,
      );

      expect(orders, [latest, latest]);
      expect(bloc.order, latest);
    },
  );

  test('another account starts in Odoo\'s order again', () async {
    bloc.add(const SortMOList('create_date desc, id desc'));
    await loaded();

    bloc.add(const ResetMOList());
    await bloc.stream.firstWhere((s) => s is MOListInitial);

    expect(bloc.order, isEmpty);
  });

  test('the first sort choice is Odoo\'s own order', () {
    expect(manufacturingOrderSorts.values.first, isEmpty);
  });
}
