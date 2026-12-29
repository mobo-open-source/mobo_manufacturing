import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/DashboardHome/dashboard_navigation.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/mo_list_state.dart';
import 'package:mobo_manufacturing_app/WorkOrders/providers/work_order_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';

class _MockMoBloc extends MockBloc<MOListEvent, MOListState>
    implements MOListBloc {}

class _MockWorkOrders extends Mock
    with ChangeNotifier
    implements WorkOrderProvider {}

class _FakeMoEvent extends Fake implements MOListEvent {}

void main() {
  late _MockMoBloc mo;
  late _MockWorkOrders workOrders;
  late BuildContext context;

  setUpAll(() {
    registerFallbackValue(_FakeMoEvent());
  });

  setUp(() {
    mo = _MockMoBloc();
    workOrders = _MockWorkOrders();
  });

  Future<void> pumpHost(WidgetTester tester) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [BlocProvider<MOListBloc>.value(value: mo)],
        child: ChangeNotifierProvider<WorkOrderProvider>.value(
          value: workOrders,
          child: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
  }

  test('the bottom bar keeps the dashboard first and scrap its own tab', () {
    expect(ShellTab.dashboard, 0);
    expect(ShellTab.manufacturingOrders, 1);
    expect(ShellTab.billsOfMaterials, 2);
    expect(ShellTab.workOrders, 3);
    expect(ShellTab.scrap, 4);
  });

  group('putting a list back as it was', () {
    testWidgets('manufacturing orders: the list opens as it first does', (
      tester,
    ) async {
      await pumpHost(tester);

      final reset = dashboardLinkResetter(
        context,
        DashboardMetric.delayedOrders.link,
      );
      verifyNever(() => mo.add(any()));
      reset();

      expect(
        verify(() => mo.add(captureAny())).captured.single,
        isA<RestoreDefaultFilters>(),
      );
    });

    testWidgets('work orders: the filter and the work center are cleared', (
      tester,
    ) async {
      await pumpHost(tester);

      dashboardLinkResetter(
        context,
        const DashboardLink(DashboardTab.workOrders, workCenterId: 4),
      )();

      verify(() => workOrders.clearFilters()).called(1);
    });

    testWidgets('can be called after the screen is gone', (tester) async {
      await pumpHost(tester);
      final reset = dashboardLinkResetter(
        context,
        DashboardMetric.draftOrders.link,
      );

      // Its context is no longer usable, as in a screen's dispose.
      await tester.pumpWidget(const SizedBox());
      reset();

      verify(() => mo.add(any())).called(1);
    });
  });

  testWidgets('manufacturing orders: the list filter of the card', (
    tester,
  ) async {
    await pumpHost(tester);

    applyDashboardLink(context, DashboardMetric.delayedOrders.link);

    final event =
        verify(() => mo.add(captureAny())).captured.single
            as ApplyFiltersAndGroupBy;
    expect(event.filters, ['delays']);
    expect(event.groupBy, isNull);
  });

  testWidgets('work orders: the status filter, and no stale work center', (
    tester,
  ) async {
    await pumpHost(tester);

    applyDashboardLink(
      context,
      const DashboardLink(DashboardTab.workOrders, filters: ['blocked']),
    );

    verifyInOrder([
      () => workOrders.setWorkCenterFilter(null),
      () => workOrders.setStatusFilter(['blocked']),
    ]);
  });

  testWidgets('work orders: one work center, any status', (tester) async {
    await pumpHost(tester);

    applyDashboardLink(
      context,
      const DashboardLink(DashboardTab.workOrders, workCenterId: 4),
    );

    // The work center first, then the reload that picks it up.
    verifyInOrder([
      () => workOrders.setWorkCenterFilter(4),
      () => workOrders.setStatusFilter(<String>[]),
    ]);
  });

  testWidgets('only the destination list is touched', (tester) async {
    await pumpHost(tester);

    applyDashboardLink(context, DashboardMetric.draftOrders.link);

    verify(() => mo.add(any())).called(1);
    verifyZeroInteractions(workOrders);
  });
}
