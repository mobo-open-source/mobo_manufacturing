import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/DashboardHome/pages/dashboard_link_screen.dart';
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
    implements WorkOrderProvider {
  /// What the real provider does as it clears its filters.
  void ping() => notifyListeners();
}

class _FakeMoEvent extends Fake implements MOListEvent {}

/// The screen a dashboard card opens: the list, narrowed, with a way back.
void main() {
  late _MockMoBloc mo;
  late _MockWorkOrders workOrders;

  setUpAll(() {
    registerFallbackValue(_FakeMoEvent());
  });

  setUp(() {
    mo = _MockMoBloc();
    workOrders = _MockWorkOrders();
  });

  /// A dashboard that opens [link]'s screen, with a stub list.
  Future<void> openFrom(WidgetTester tester, DashboardLink link) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [BlocProvider<MOListBloc>.value(value: mo)],
        child: ChangeNotifierProvider<WorkOrderProvider>.value(
          value: workOrders,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => DashboardLinkScreen(
                          link: link,
                          bodyBuilder: (tab) => Text('the ${tab.name} list'),
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> goBack(WidgetTester tester) async {
    await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
    await tester.pump();
    // The pop transition takes longer than the push one did here; the route
    // leaves the tree a frame after it ends, and the screen's filter reset runs
    // a frame after that.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump();
  }

  test('each list has its own title', () {
    expect(
      DashboardLinkScreen.titleOf(DashboardTab.manufacturingOrders),
      'Manufacturing Orders',
    );
    expect(DashboardLinkScreen.titleOf(DashboardTab.workOrders), 'Work Orders');
  });

  testWidgets('opens a screen of its own, with the list and a title', (
    tester,
  ) async {
    await openFrom(tester, DashboardMetric.delayedOrders.link);

    expect(find.text('Manufacturing Orders'), findsOneWidget);
    expect(find.text('the manufacturingOrders list'), findsOneWidget);
    expect(find.byIcon(HugeIcons.strokeRoundedArrowLeft01), findsOneWidget);
  });

  testWidgets('manufacturing orders: narrowed as the card counted', (
    tester,
  ) async {
    await openFrom(tester, DashboardMetric.delayedOrders.link);

    final event =
        verify(() => mo.add(captureAny())).captured.single
            as ApplyFiltersAndGroupBy;
    expect(event.filters, ['delays']);
  });

  testWidgets('work orders: narrowed to the work center and status', (
    tester,
  ) async {
    await openFrom(
      tester,
      const DashboardLink(
        DashboardTab.workOrders,
        filters: ['late'],
        workCenterId: 4,
      ),
    );

    expect(find.text('Work Orders'), findsOneWidget);
    verifyInOrder([
      () => workOrders.setWorkCenterFilter(4),
      () => workOrders.setStatusFilter(['late']),
    ]);
  });

  testWidgets('the filter is set once, after the list is built', (
    tester,
  ) async {
    final log = <String>[];
    when(() => mo.add(any())).thenAnswer((_) => log.add('filter'));

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [BlocProvider<MOListBloc>.value(value: mo)],
        child: MaterialApp(
          home: DashboardLinkScreen(
            link: DashboardMetric.draftOrders.link,
            bodyBuilder: (_) {
              log.add('built');
              return const Text('list');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // The list asks for its own first load as it opens; the filter comes after
    // it, or that load would overtake it.
    expect(log.first, 'built');
    expect(log.where((entry) => entry == 'filter'), hasLength(1));
    expect(log.indexOf('filter'), greaterThan(log.indexOf('built')));
  });

  testWidgets('going back puts the list back as the tab opens it', (
    tester,
  ) async {
    await openFrom(tester, DashboardMetric.delayedOrders.link);
    clearInteractions(mo);

    await goBack(tester);

    expect(find.text('the manufacturingOrders list'), findsNothing);
    expect(
      verify(() => mo.add(captureAny())).captured.single,
      isA<RestoreDefaultFilters>(),
    );
  });

  testWidgets(
    'clearing the work orders\' filters as the screen closes is safe',
    (tester) async {
      // The real provider notifies its listeners as it clears; doing that while
      // the screen is being torn down is an error in Flutter.
      when(
        () => workOrders.clearFilters(),
      ).thenAnswer((_) => workOrders.ping());

      await openFrom(
        tester,
        const DashboardLink(DashboardTab.workOrders, filters: ['ready']),
      );

      await goBack(tester);

      expect(tester.takeException(), isNull);
      verify(() => workOrders.clearFilters()).called(1);
    },
  );

  testWidgets('going back from work orders clears them too', (tester) async {
    await openFrom(
      tester,
      const DashboardLink(DashboardTab.workOrders, filters: ['ready']),
    );

    await goBack(tester);

    verify(() => workOrders.clearFilters()).called(1);
  });
}
