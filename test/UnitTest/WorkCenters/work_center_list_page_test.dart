import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_shimmer.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_work_centers.dart'
    show WorkCenterStatusDot;
import 'package:mobo_manufacturing_app/WorkCenters/pages/work_center_detail_page.dart';
import 'package:mobo_manufacturing_app/WorkCenters/pages/work_center_form_page.dart';
import 'package:mobo_manufacturing_app/WorkCenters/pages/work_center_list_page.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_service.dart';
import 'package:mobo_manufacturing_app/WorkCenters/widgets/work_center_card.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';

import '../BoM/bom_fixtures.dart';
import '../BoM/bom_harness.dart';
import 'work_center_fixtures.dart';

/// The Work Centers screen: what it shows while loading, when it fails, when it
/// is empty and when it has rows; search, filters, grouping; who may create.
void main() {
  late FakeOdoo odoo;
  late int serverNumber;

  setUp(() {
    WorkCenterService.clearCache();
    odoo = FakeOdoo();
    serverNumber = DateTime.now().microsecondsSinceEpoch;
    installWorkCenterSchema(odoo, OdooVersion.v18);
    odoo.on(
      'mrp.workcenter.tag.read',
      (_) => [
        {'id': 3, 'name': 'Heavy', 'color': 2},
      ],
    );
    odoo.on(
      'mrp.workcenter.tag.search_read',
      (_) => [
        {'id': 3, 'name': 'Heavy', 'color': 2},
      ],
    );
  });

  WorkCenterService service({bool manager = true, bool multi = false}) =>
      workCenterServiceFor(
        odoo,
        server: 'list-$serverNumber',
        manager: manager,
        multiCompany: multi,
      );

  Future<void> openList(
    WidgetTester tester, {
    bool manager = true,
    bool multi = false,
  }) async {
    usePhoneScreen(tester);
    await tester.pumpWidget(
      bomApp(
        home: WorkCentersPage(
          service: service(manager: manager, multi: multi),
        ),
      ),
    );
  }

  void rows(List<Map<String, dynamic>> value) {
    odoo.on('mrp.workcenter.search_read', (_) => value);
    odoo.on('mrp.workcenter.search_count', (_) => value.length);
  }

  Map<String, dynamic> lastRead() =>
      odoo.callsTo('mrp.workcenter.search_read').last;

  testWidgets('shows solid blocks while the first page loads', (tester) async {
    final pending = Pending<List<Map<String, dynamic>>>();
    odoo.on('mrp.workcenter.search_read', (_) => pending.future);
    odoo.on('mrp.workcenter.search_count', (_) => 0);

    await openList(tester);
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(BomListShimmer), findsOneWidget);
    expect(find.byType(WorkCenterCard), findsNothing);

    pending.complete([wcRow(1, 'Assembly')]);
    await settle(tester);

    expect(find.byType(BomListShimmer), findsNothing);
    expect(find.byType(WorkCenterCard), findsOneWidget);
  });

  testWidgets('lists what Odoo\'s overview shows for each work center', (
    tester,
  ) async {
    rows([
      wcRow(
        1,
        'Assembly',
        code: 'A-1',
        state: 'done',
        tags: [3],
        count: 9,
        ready: 4,
        progress: 2,
        late: 1,
        oee: 78.4,
      ),
      wcRow(2, 'Paint'),
    ]);

    await openList(tester);
    await settle(tester);

    expect(find.text('Assembly'), findsOneWidget);
    expect(find.text('Code: A-1'), findsOneWidget);
    // Tags are not shown on the list card (they stay a filter and on the detail).
    expect(find.text('Heavy'), findsNothing);
    expect(find.text('4 to launch · 2 in progress · 1 late'), findsOneWidget);
    expect(find.text('OEE 78%'), findsOneWidget);
    expect(find.text('Paint'), findsOneWidget);
    expect(find.text('No work orders'), findsOneWidget);
  });

  testWidgets('a card has no status dot', (tester) async {
    rows([wcRow(1, 'Assembly', state: 'done')]);

    await openList(tester);
    await settle(tester);

    expect(find.byType(WorkCenterStatusDot), findsNothing);
  });

  testWidgets('an archived one is marked', (tester) async {
    rows([wcRow(1, 'Old Line', active: false)]);

    await openList(tester);
    await settle(tester);

    expect(find.text('Archived'), findsOneWidget);
  });

  group('who may create', () {
    testWidgets('a manager has the create button', (tester) async {
      rows([wcRow(1, 'Assembly')]);
      await openList(tester);
      await settle(tester);

      expect(find.byKey(const ValueKey('createWorkCenter')), findsOneWidget);
    });

    testWidgets('a plain user does not', (tester) async {
      rows([wcRow(1, 'Assembly')]);
      await openList(tester, manager: false);
      await settle(tester);

      expect(find.byKey(const ValueKey('createWorkCenter')), findsNothing);
      expect(find.byType(WorkCenterCard), findsOneWidget);
    });

    testWidgets('the button opens the form', (tester) async {
      rows([wcRow(1, 'Assembly')]);
      odoo.on('mrp.workcenter.default_get', (_) => <String, dynamic>{});
      await openList(tester);
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('createWorkCenter')));
      await settle(tester, frames: 12);

      expect(find.byType(WorkCenterFormPage), findsOneWidget);
      expect(find.text('New Work Center'), findsOneWidget);
    });
  });

  group('when nothing is shown', () {
    testWidgets('a failure says why, centered, and Retry loads again', (
      tester,
    ) async {
      var broken = true;
      odoo.on('mrp.workcenter.search_read', (_) {
        if (broken) throw NoInternetException('No internet connection.');
        return [wcRow(1, 'Assembly')];
      });
      odoo.on('mrp.workcenter.search_count', (_) => 1);

      await openList(tester);
      await settle(tester);

      expect(find.textContaining('No internet connection'), findsOneWidget);
      expect(find.byType(ListView), findsNothing);

      broken = false;
      await tester.tap(find.text('Retry'));
      await settle(tester);

      expect(find.byType(WorkCenterCard), findsOneWidget);
    });

    testWidgets('no work centers at all invites a manager to create one', (
      tester,
    ) async {
      rows([]);
      await openList(tester);
      await settle(tester);

      expect(find.text('No work centers yet'), findsOneWidget);
      expect(find.text('Tap + to create the first one'), findsOneWidget);
    });

    testWidgets('a plain user is not told to create', (tester) async {
      rows([]);
      await openList(tester, manager: false);
      await settle(tester);

      expect(find.text('No work centers yet'), findsOneWidget);
      expect(find.text('Tap + to create the first one'), findsNothing);
    });

    testWidgets('a search with no match offers to clear it', (tester) async {
      var term = '';
      odoo.on('mrp.workcenter.search_read', (payload) {
        final domain = (payload['args'] as List).first as List;
        return domain.isEmpty ? [wcRow(1, 'Assembly')] : <dynamic>[];
      });
      odoo.on('mrp.workcenter.search_count', (payload) {
        final domain = (payload['args'] as List).first as List;
        term = domain.isEmpty ? '' : 'x';
        return domain.isEmpty ? 1 : 0;
      });

      await openList(tester);
      await settle(tester);
      await tester.enterText(find.byType(TextField).first, 'zzz');
      await tester.pump(const Duration(milliseconds: 600));
      await settle(tester);

      expect(term, 'x');
      expect(find.text('No results found'), findsOneWidget);

      await tester.tap(find.text('Clear All Filters'));
      // The emptied search box reaches the list after its pause.
      await tester.pump(const Duration(milliseconds: 600));
      await settle(tester);

      expect(find.byType(WorkCenterCard), findsOneWidget);
    });
  });

  group('search and filters', () {
    setUp(
      () => rows([
        wcRow(1, 'Assembly', tags: [3]),
        wcRow(2, 'Paint'),
      ]),
    );

    testWidgets('typing searches the name and the code, after a pause', (
      tester,
    ) async {
      await openList(tester);
      await settle(tester);
      final before = odoo.callsTo('mrp.workcenter.search_read').length;

      await tester.enterText(find.byType(TextField).first, 'pai');
      await tester.pump(const Duration(milliseconds: 100));
      // Still typing: nothing asked yet.
      expect(odoo.callsTo('mrp.workcenter.search_read').length, before);

      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester);

      expect((lastRead()['args'] as List).first, [
        '|',
        ['name', 'ilike', 'pai'],
        ['code', 'ilike', 'pai'],
      ]);
    });

    Future<void> openSheet(WidgetTester tester) async {
      // The test font is far wider than the app's; scaled down the sheet
      // measures about what a phone shows.
      tester.platformDispatcher.textScaleFactorTestValue = 0.55;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openList(tester);
      await settle(tester);
      await tester.tap(find.byIcon(Icons.filter_alt_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('the sheet offers tag and archive, and no status', (
      tester,
    ) async {
      await openSheet(tester);

      for (final label in ['Tag', 'Heavy', 'Archive', 'Archived']) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      // Status is still a way to group, but no longer a filter.
      for (final label in ['Status', 'Idle', 'In Progress', 'Blocked']) {
        expect(find.text(label), findsNothing, reason: label);
      }
    });

    testWidgets('a tag and archived are filters too', (tester) async {
      await openSheet(tester);

      await tester.tap(find.text('Heavy').last);
      // The Active Filters block appears at the top of the tab and the sheet
      // grows to make room for it.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Archived').last);
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await settle(tester);

      expect((lastRead()['args'] as List).first, [
        [
          'tag_ids',
          'in',
          [3],
        ],
        ['active', '=', false],
      ]);
      expect(find.text('2 Active'), findsOneWidget);
    });

    Future<void> openGroupBy(WidgetTester tester, {bool multi = false}) async {
      tester.platformDispatcher.textScaleFactorTestValue = 0.55;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openList(tester, multi: multi);
      await settle(tester);
      await tester.tap(find.byIcon(Icons.filter_alt_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Group By'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('grouping by company shows the groups, which fold', (
      tester,
    ) async {
      rows([
        wcRow(1, 'Assembly', company: 'Acme'),
        wcRow(2, 'Paint', company: 'Acme'),
        wcRow(3, 'Weld'),
      ]);
      await openGroupBy(tester, multi: true);

      await tester.tap(find.text('Company'));
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await settle(tester);

      expect(
        lastRead()['kwargs'],
        containsPair('order', 'company_id, sequence, id'),
      );
      expect(find.text('2 work centers'), findsOneWidget);
      expect(find.text('1 work center'), findsOneWidget);

      // Folding a group hides its cards.
      expect(find.text('Paint'), findsOneWidget);
      await tester.tap(find.text('2 work centers'));
      await tester.pump();
      expect(find.text('Paint'), findsNothing);
      expect(find.text('Weld'), findsOneWidget);
    });

    testWidgets('company grouping is offered only with several companies', (
      tester,
    ) async {
      await openGroupBy(tester, multi: true);

      expect(find.text('Company'), findsOneWidget);
    });

    testWidgets('grouping by status is not offered', (tester) async {
      await openGroupBy(tester, multi: true);

      expect(find.text('Status'), findsNothing);
    });

    testWidgets('with one company there is nothing to group by', (
      tester,
    ) async {
      await openGroupBy(tester);

      expect(find.text('None'), findsOneWidget);
      expect(find.text('Company'), findsNothing);
      expect(find.text('Status'), findsNothing);
    });
  });

  group('opening a work center', () {
    testWidgets('a tap opens its detail', (tester) async {
      installWorkCenter(odoo, OdooVersion.v18);
      rows([wcRow(7, 'Assembly Line')]);
      odoo.on('mrp.workcenter.search_read', (payload) {
        final domain = (payload['args'] as List).first as List;
        // The detail asks for one record by id.
        return domain.isNotEmpty &&
                domain.first is List &&
                (domain.first as List).first == 'id'
            ? [wcDetailRow(OdooVersion.v18)]
            : [wcRow(7, 'Assembly Line')];
      });

      await openList(tester);
      await settle(tester);
      await tester.tap(find.text('Assembly Line'));
      await settle(tester, frames: 14);

      expect(find.byType(WorkCenterDetailPage), findsOneWidget);
    });
  });

  testWidgets('pulling down asks again without a placeholder', (tester) async {
    rows([wcRow(1, 'Assembly')]);
    await openList(tester);
    await settle(tester);
    final before = odoo.callsTo('mrp.workcenter.search_read').length;

    await tester.fling(find.byType(ListView), const Offset(0, 800), 1000);
    await tester.pump();
    expect(find.byType(BomListShimmer), findsNothing);
    await settle(tester, frames: 30);

    expect(
      odoo.callsTo('mrp.workcenter.search_read').length,
      greaterThan(before),
    );
    expect(find.text('Assembly'), findsOneWidget);
  });
}
