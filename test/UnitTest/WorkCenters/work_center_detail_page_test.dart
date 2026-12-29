import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_fields.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_shimmer.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_work_centers.dart'
    show WorkCenterStatusDot;
import 'package:mobo_manufacturing_app/WorkCenters/pages/work_center_detail_page.dart';
import 'package:mobo_manufacturing_app/WorkCenters/pages/work_center_form_page.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';

import '../BoM/bom_fixtures.dart';
import '../BoM/bom_harness.dart';
import 'work_center_fixtures.dart';

class _Holder {
  Object? value = 'not popped';
}

/// One work center, read-only: what it shows on each Odoo version, what each
/// kind of user can do, and how it goes back.
void main() {
  late FakeOdoo odoo;
  late int serverNumber;

  setUp(() {
    WorkCenterService.clearCache();
    odoo = FakeOdoo();
    serverNumber = DateTime.now().microsecondsSinceEpoch;
  });

  WorkCenterService service({bool manager = true, bool multi = false}) =>
      workCenterServiceFor(
        odoo,
        server: 'detail-$serverNumber',
        manager: manager,
        multiCompany: multi,
      );

  Future<_Holder> openDetail(
    WidgetTester tester, {
    bool manager = true,
    bool multi = false,
    ValueChanged<DashboardLink>? onOpenWorkOrders,
  }) async {
    usePhoneScreen(tester, height: 9000);
    final result = _Holder();
    final svc = service(manager: manager, multi: multi);

    await tester.pumpWidget(
      bomApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result.value = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => WorkCenterDetailPage(
                        workCenterId: 7,
                        service: svc,
                        onOpenWorkOrders: onOpenWorkOrders,
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    return result;
  }

  testWidgets('shows solid blocks while loading', (tester) async {
    installWorkCenter(odoo, OdooVersion.v18);
    final pending = Pending<List<Map<String, dynamic>>>();
    odoo.on('mrp.workcenter.search_read', (_) => pending.future);

    await openDetail(tester);
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(BomFormShimmer), findsOneWidget);
    expect(find.text('Assembly Line'), findsNothing);

    pending.complete([wcDetailRow(OdooVersion.v18)]);
    await settle(tester);

    expect(find.byType(BomFormShimmer), findsNothing);
    expect(find.text('Assembly Line'), findsOneWidget);
  });

  group('content', () {
    for (final version in OdooVersion.values) {
      testWidgets('reads a work center from Odoo ${version.name}', (
        tester,
      ) async {
        installWorkCenter(odoo, version);

        await openDetail(tester);
        await settle(tester);

        // Header: the name, what it is doing, its code and tags.
        expect(find.text('Assembly Line'), findsOneWidget);
        expect(find.text('Work orders are in progress'), findsOneWidget);
        expect(find.text('AL-1'), findsOneWidget);
        // The tags sit on the right of their label, on the same row.
        expect(find.text('Tags'), findsOneWidget);
        expect(find.text('Heavy'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Tags')).dx,
          lessThan(tester.getTopLeft(find.text('Heavy')).dx),
        );

        // Odoo's own counts.
        expect(find.text('To Launch'), findsOneWidget);
        expect(find.text('4'), findsOneWidget);
        expect(find.text('In Progress'), findsOneWidget);
        expect(find.text('Late'), findsOneWidget);

        // Last month.
        expect(find.text('78%'), findsOneWidget);
        expect(find.text('3.5 h'), findsOneWidget);
        expect(find.text('10 h'), findsOneWidget);
        expect(find.text('92%'), findsOneWidget);

        // General information.
        expect(find.text('Standard 40 hours/week'), findsOneWidget);
        expect(find.text('85 %'), findsOneWidget);
        expect(find.text('Paint Booth'), findsOneWidget);
        expect(find.text('42.5'), findsOneWidget);
        final old = version == OdooVersion.v17 || version == OdooVersion.v18;
        // The work center's own capacity (the table has a column of that name).
        expect(
          find.descendant(
            of: find.byType(BomValueRow),
            matching: find.text('Capacity'),
          ),
          old ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('WC-0007'),
          version == OdooVersion.v20 ? findsOneWidget : findsNothing,
        );

        // Product capacities and the description.
        expect(find.textContaining('Product Capacities'), findsOneWidget);
        // As a table: one column each, the unit and the times apart.
        final table = find.byType(DataTable);
        Finder inTable(String text) =>
            find.descendant(of: table, matching: find.text(text));
        for (final heading in [
          'Product',
          'Capacity',
          'Unit',
          'Setup',
          'Cleanup',
        ]) {
          expect(inTable(heading), findsOneWidget, reason: heading);
        }
        expect(inTable('Table'), findsOneWidget);
        expect(inTable('4.00'), findsOneWidget);
        expect(inTable('Units'), findsOneWidget);
        expect(inTable('10 min'), findsOneWidget);
        expect(inTable('5 min'), findsOneWidget);
        expect(find.textContaining('Main line'), findsOneWidget);
        expect(find.textContaining('Second shift only'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('an archived one is marked and can be restored', (
      tester,
    ) async {
      installWorkCenter(odoo, OdooVersion.v18, active: false);

      await openDetail(tester);
      await settle(tester);

      expect(find.text('Archived'), findsOneWidget);
      // At the top right of the header, on the title's row and past its end.
      expect(
        tester.getCenter(find.text('Archived')).dy,
        closeTo(tester.getCenter(find.text('Assembly Line')).dy, 4),
      );
      expect(
        tester.getTopLeft(find.text('Archived')).dx,
        greaterThan(tester.getTopRight(find.text('Assembly Line')).dx),
      );
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Unarchive'), findsOneWidget);
    });

    testWidgets('a work center with nothing to show leaves those cards out', (
      tester,
    ) async {
      installWorkCenter(odoo, OdooVersion.v19);
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => [
          {
            ...wcDetailRow(OdooVersion.v19),
            'note': false,
            'tag_ids': [],
            'alternative_workcenter_ids': [],
          },
        ],
      );
      odoo.on('mrp.workcenter.capacity.search_read', (_) => <dynamic>[]);

      await openDetail(tester);
      await settle(tester);

      expect(find.text('Description'), findsNothing);
      expect(find.textContaining('Product Capacities'), findsNothing);
      expect(find.text('Alternative Work Centers'), findsNothing);
    });

    testWidgets('a capacity for all products says so (Odoo 19+)', (
      tester,
    ) async {
      installWorkCenter(odoo, OdooVersion.v19);
      odoo.on(
        'mrp.workcenter.capacity.search_read',
        (_) => [
          {
            'id': 12,
            'product_id': false,
            'product_uom_id': [1, 'Units'],
            'capacity': 8.0,
            'time_start': 0.0,
            'time_stop': 0.0,
          },
        ],
      );

      await openDetail(tester);
      await settle(tester);

      expect(find.text('All Products'), findsOneWidget);
      expect(find.text('8.00'), findsOneWidget);
      expect(find.text('Units'), findsOneWidget);
    });
  });

  testWidgets('has no status dot in the header', (tester) async {
    installWorkCenter(odoo, OdooVersion.v18);
    await openDetail(tester);
    await settle(tester);

    expect(find.byType(WorkCenterStatusDot), findsNothing);
    // What it is doing is still said in words.
    expect(find.text('Work orders are in progress'), findsOneWidget);
  });

  group('when it cannot be shown', () {
    testWidgets('a failure says why, and Retry loads it again', (tester) async {
      installWorkCenter(odoo, OdooVersion.v18);
      var broken = true;
      odoo.on('mrp.workcenter.search_read', (_) {
        if (broken) throw NoInternetException('No internet connection.');
        return [wcDetailRow(OdooVersion.v18)];
      });

      await openDetail(tester);
      await settle(tester);

      expect(find.textContaining('No internet connection'), findsOneWidget);
      expect(find.byIcon(Icons.more_vert), findsNothing);

      broken = false;
      await tester.tap(find.text('Retry'));
      await settle(tester);

      expect(find.text('Assembly Line'), findsOneWidget);
    });

    testWidgets('one that is gone says so', (tester) async {
      installWorkCenter(odoo, OdooVersion.v18);
      odoo.on('mrp.workcenter.search_read', (_) => <dynamic>[]);

      await openDetail(tester);
      await settle(tester);

      expect(find.textContaining('could not be found'), findsOneWidget);
    });
  });

  group('who may change it', () {
    setUp(() => installWorkCenter(odoo, OdooVersion.v18));

    testWidgets('a plain user can only read', (tester) async {
      await openDetail(tester, manager: false);
      await settle(tester);

      expect(find.text('Assembly Line'), findsOneWidget);
      expect(find.byTooltip('Edit Work Center'), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsNothing);
    });

    testWidgets('a manager can edit, duplicate, archive and delete', (
      tester,
    ) async {
      await openDetail(tester);
      await settle(tester);

      expect(find.byTooltip('Edit Work Center'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump(const Duration(milliseconds: 300));
      for (final item in ['Duplicate', 'Archive', 'Delete']) {
        expect(find.text(item), findsOneWidget, reason: item);
      }
    });

    testWidgets('edit opens the form on this work center', (tester) async {
      await openDetail(tester);
      await settle(tester);

      await tester.tap(find.byTooltip('Edit Work Center'));
      await settle(tester, frames: 14);

      expect(find.byType(WorkCenterFormPage), findsOneWidget);
      expect(find.text('Edit Work Center'), findsOneWidget);
    });
  });

  group('actions', () {
    setUp(() => installWorkCenter(odoo, OdooVersion.v18));

    Future<void> chooseFromMenu(WidgetTester tester, String item) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(item));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('delete asks first, then goes back with a change', (
      tester,
    ) async {
      odoo.on('mrp.workcenter.unlink', (_) => true);
      final result = await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Delete');
      expect(find.text('Delete Work Center?'), findsOneWidget);
      expect(odoo.callsTo('mrp.workcenter.unlink'), isEmpty);

      await tester.tap(find.text('Delete').last);
      await settle(tester);

      expect(odoo.argsOf('mrp.workcenter.unlink'), [
        [7],
      ]);
      expect(result.value, true);
    });

    testWidgets('cancelling the delete changes nothing', (tester) async {
      await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Delete');
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      expect(odoo.callsTo('mrp.workcenter.unlink'), isEmpty);
      expect(find.text('Assembly Line'), findsOneWidget);
    });

    testWidgets('a refused delete says why and stays', (tester) async {
      odoo.on(
        'mrp.workcenter.unlink',
        (_) => throw StateError('Work orders still use it'),
      );
      final result = await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Delete');
      await tester.tap(find.text('Delete').last);
      await settle(tester);

      expect(find.text('Assembly Line'), findsOneWidget);
      expect(result.value, 'not popped');
    });

    testWidgets('archive asks first, then archives and reloads', (
      tester,
    ) async {
      odoo.on('mrp.workcenter.action_archive', (_) => true);
      await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Archive');
      expect(find.text('Archive Work Center?'), findsOneWidget);

      await tester.tap(find.text('Archive').last);
      await settle(tester);

      expect(odoo.argsOf('mrp.workcenter.action_archive'), [
        [7],
      ]);
      // Read again afterwards.
      expect(odoo.callsTo('mrp.workcenter.search_read').length, greaterThan(1));
    });

    testWidgets('restoring needs no question', (tester) async {
      installWorkCenter(odoo, OdooVersion.v18, active: false);
      odoo.on('mrp.workcenter.action_unarchive', (_) => true);
      await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Unarchive');
      await settle(tester);

      expect(odoo.callsTo('mrp.workcenter.action_unarchive'), hasLength(1));
    });

    testWidgets('duplicate opens the copy', (tester) async {
      odoo.on('mrp.workcenter.copy', (_) => 8);
      await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Duplicate');
      await settle(tester, frames: 14);

      expect(odoo.argsOf('mrp.workcenter.copy'), [
        [7],
      ]);
      expect(
        find.byType(WorkCenterDetailPage, skipOffstage: false),
        findsNWidgets(2),
      );
    });
  });

  group('work orders', () {
    setUp(() => installWorkCenter(odoo, OdooVersion.v18));

    testWidgets('the button and the counts lead to this center\'s orders', (
      tester,
    ) async {
      final opened = <DashboardLink>[];
      await openDetail(tester, onOpenWorkOrders: opened.add);
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('openWorkOrders')));
      await tester.tap(find.text('To Launch'));
      await tester.tap(find.text('Late'));

      expect(
        [for (final link in opened) link.filters],
        [
          ['ready', 'progress'],
          ['ready'],
          ['late'],
        ],
      );
      for (final link in opened) {
        expect(link.tab, DashboardTab.workOrders);
        expect(link.workCenterId, 7);
      }
    });

    testWidgets('a count of zero does not lead anywhere', (tester) async {
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => [
          {...wcDetailRow(OdooVersion.v18), 'workorder_late_count': 0},
        ],
      );
      final opened = <DashboardLink>[];
      await openDetail(tester, onOpenWorkOrders: opened.add);
      await settle(tester);

      await tester.tap(find.text('Late'));

      expect(opened, isEmpty);
    });

    testWidgets('without a way to open them there is no button', (
      tester,
    ) async {
      await openDetail(tester);
      await settle(tester);

      expect(find.byKey(const ValueKey('openWorkOrders')), findsNothing);
      expect(find.text('To Launch'), findsOneWidget);
    });
  });

  group('going back', () {
    testWidgets('with nothing changed reports false', (tester) async {
      installWorkCenter(odoo, OdooVersion.v18);
      final result = await openDetail(tester);
      await settle(tester);

      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await settle(tester);

      expect(result.value, false);
    });
  });
}
