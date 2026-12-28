import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_bloc.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/DashboardHome/pages/dashboard_page.dart';
import 'package:mobo_manufacturing_app/DashboardHome/service/dashboard_service.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_cards.dart';
import 'package:mobo_manufacturing_app/WorkCenters/pages/work_center_detail_page.dart';
import 'package:mobo_manufacturing_app/WorkCenters/pages/work_center_list_page.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_service.dart';

import '../BoM/bom_fixtures.dart';
import '../BoM/bom_harness.dart';
import '../WorkCenters/work_center_fixtures.dart';

/// The Work Centers heading of the dashboard and its *View all*.
void main() {
  late FakeOdoo dashboardOdoo;
  late FakeOdoo centersOdoo;

  setUp(() {
    WorkCenterService.clearCache();
    dashboardOdoo = FakeOdoo();
    dashboardOdoo.on('mrp.workcenter.fields_get', (_) => <String, dynamic>{});
    for (final model in ['mrp.production']) {
      dashboardOdoo.on('$model.search_count', (_) => 1);
    }
    dashboardOdoo.on('mrp.workcenter.search_read', (_) => <dynamic>[]);

    centersOdoo = FakeOdoo();
    installWorkCenter(centersOdoo, OdooVersion.v18);
    centersOdoo.on('mrp.workcenter.tag.search_read', (_) => <dynamic>[]);
    centersOdoo.on('mrp.workcenter.search_read', (payload) {
      final domain = (payload['args'] as List).first as List;
      final byId =
          domain.isNotEmpty &&
          domain.first is List &&
          (domain.first as List).first == 'id';
      return byId
          ? [wcDetailRow(OdooVersion.v18)]
          : [wcRow(7, 'Assembly Line', count: 9, ready: 4)];
    });
    centersOdoo.on('mrp.workcenter.search_count', (_) => 1);
  });

  Future<List<DashboardLink>> openDashboard(WidgetTester tester) async {
    usePhoneScreen(tester, height: 9000);
    final opened = <DashboardLink>[];
    final bloc = DashboardBloc(
      DashboardService(
        call: dashboardOdoo.call,
        ensureOnline: () async {},
        now: () => DateTime(2026, 10, 15, 9),
      ),
    );
    addTearDown(bloc.close);

    await tester.pumpWidget(
      bomApp(
        home: Scaffold(
          body: BlocProvider.value(
            value: bloc,
            child: DashboardPage(
              userName: 'Ana',
              clock: () => DateTime(2026, 10, 15, 9),
              onOpen: opened.add,
              workCenterService: workCenterServiceFor(
                centersOdoo,
                server: 'view-all-${DateTime.now().microsecondsSinceEpoch}',
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return opened;
  }

  testWidgets('the Work Centers heading has View all, and only it', (
    tester,
  ) async {
    await openDashboard(tester);

    expect(find.text('Work Centers'), findsOneWidget);
    expect(find.text('View all'), findsOneWidget);
    // Beside the heading, at its right end.
    expect(
      tester.getCenter(find.text('View all')).dx,
      greaterThan(tester.getCenter(find.text('Work Centers')).dx),
    );
  });

  testWidgets('View all opens the Work Centers screen with its list', (
    tester,
  ) async {
    await openDashboard(tester);

    await tester.tap(find.text('View all'));
    await settle(tester, frames: 14);

    expect(find.byType(WorkCentersPage), findsOneWidget);
    expect(find.text('Assembly Line'), findsOneWidget);
  });

  testWidgets('going back returns to the dashboard', (tester) async {
    await openDashboard(tester);
    await tester.tap(find.text('View all'));
    await settle(tester, frames: 14);

    await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
    await settle(tester, frames: 14);

    expect(find.byType(WorkCentersPage), findsNothing);
    expect(find.byType(DashboardSectionTitle), findsWidgets);
  });

  testWidgets('work orders asked for from a work center open over it', (
    tester,
  ) async {
    final opened = await openDashboard(tester);
    await tester.tap(find.text('View all'));
    await settle(tester, frames: 14);
    await tester.tap(find.text('Assembly Line'));
    await settle(tester, frames: 14);
    expect(find.byType(WorkCenterDetailPage), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('openWorkOrders')));
    await settle(tester, frames: 14);

    // The dashboard was told what to open; the work center screens stay
    // underneath, so back returns to them.
    expect(opened.single.tab, DashboardTab.workOrders);
    expect(opened.single.workCenterId, 7);
    expect(opened.single.filters, ['ready', 'progress']);
    expect(
      find.byType(WorkCenterDetailPage, skipOffstage: false),
      findsOneWidget,
    );
    expect(find.byType(WorkCentersPage, skipOffstage: false), findsOneWidget);
  });

  testWidgets('back from the work orders returns to the work center', (
    tester,
  ) async {
    usePhoneScreen(tester, height: 9000);
    final bloc = DashboardBloc(
      DashboardService(
        call: dashboardOdoo.call,
        ensureOnline: () async {},
        now: () => DateTime(2026, 10, 15, 9),
      ),
    );
    addTearDown(bloc.close);

    // A shell like the app's: it pushes a screen of its own for a link.
    await tester.pumpWidget(
      bomApp(
        home: Builder(
          builder: (shell) => Scaffold(
            body: BlocProvider.value(
              value: bloc,
              child: DashboardPage(
                userName: 'Ana',
                clock: () => DateTime(2026, 10, 15, 9),
                onOpen: (link) => Navigator.of(shell).push<void>(
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Work Orders screen')),
                      body: const SizedBox(),
                    ),
                  ),
                ),
                workCenterService: workCenterServiceFor(
                  centersOdoo,
                  server: 'back-${DateTime.now().microsecondsSinceEpoch}',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('View all'));
    await settle(tester, frames: 14);
    await tester.tap(find.text('Assembly Line'));
    await settle(tester, frames: 14);
    await tester.tap(find.byKey(const ValueKey('openWorkOrders')));
    await settle(tester, frames: 14);
    expect(find.text('Work Orders screen'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await settle(tester, frames: 14);

    expect(find.byType(WorkCenterDetailPage), findsOneWidget);
    expect(find.text('Work Orders screen'), findsNothing);
  });
}
