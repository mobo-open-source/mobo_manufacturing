import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_bloc.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_event.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_state.dart';
import 'package:mobo_manufacturing_app/BoM/pages/bom_list_page.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_shimmer.dart';
import 'package:mobo_manufacturing_app/shared/widgets/filter_group_widget.dart';

import 'bom_fixtures.dart';
import 'bom_harness.dart';

/// The Bill of Materials tab: what it shows while loading, when it fails, when
/// it is empty and when it has rows, and who may create.
void main() {
  late FakeOdoo odoo;
  late int serverNumber;

  setUp(() {
    BomService.clearCache();
    odoo = FakeOdoo();
    serverNumber = DateTime.now().microsecondsSinceEpoch;
    installSchema(odoo, OdooVersion.v18);
  });

  BomService service({Set<String> groups = const {'mrp.group_mrp_manager'}}) =>
      serviceFor(odoo, server: 'list-$serverNumber', groups: groups);

  Future<BomBloc> openList(
    WidgetTester tester, {
    Set<String> groups = const {'mrp.group_mrp_manager'},
  }) async {
    usePhoneScreen(tester);
    final svc = service(groups: groups);
    final bloc = BomBloc(svc);
    addTearDown(bloc.close);

    await tester.pumpWidget(
      bomApp(
        bloc: bloc,
        home: Scaffold(body: BomListPage(service: svc)),
      ),
    );
    return bloc;
  }

  Map<String, dynamic> row(int id, String name, {String type = 'normal'}) => {
    'id': id,
    'code': 'B-$id',
    'product_tmpl_id': [id * 10, name],
    'product_id': false,
    'type': type,
    'product_qty': 2.0,
    'product_uom_id': [1, 'Units'],
    'company_id': [1, 'My Company'],
    'active': true,
    'sequence': 1,
    'bom_line_ids': [1, 2, 3],
    'byproduct_ids': [],
    'operation_ids': [9],
  };

  testWidgets('shows a skeleton while the first page loads', (tester) async {
    final pending = Pending<List<Map<String, dynamic>>>();
    odoo.on('mrp.bom.search_read', (_) => pending.future);
    odoo.on('mrp.bom.search_count', (_) => 0);

    await openList(tester);
    await tester.pump();

    expect(find.byType(BomListShimmer), findsOneWidget);
    expect(find.text('Table'), findsNothing);

    pending.complete([row(1, 'Table')]);
    await settle(tester);

    expect(find.byType(BomListShimmer), findsNothing);
  });

  testWidgets('lists the bills of materials as cards', (tester) async {
    odoo.on(
      'mrp.bom.search_read',
      (_) => [row(1, 'Table'), row(2, 'Starter Kit', type: 'phantom')],
    );
    odoo.on('mrp.bom.search_count', (_) => 2);

    await openList(tester);
    await settle(tester);

    expect(find.text('Table'), findsOneWidget);
    expect(find.text('Starter Kit'), findsOneWidget);
    expect(find.text('Manufacture'), findsOneWidget);
    expect(find.text('Kit'), findsOneWidget);
    expect(find.text('Reference: B-1'), findsOneWidget);
    expect(find.text('Quantity: 2 Units'), findsNWidgets(2));
    expect(find.text('3 components · 1 operation'), findsNWidgets(2));
    // The header counts what is there.
    expect(find.text('1-2 / 2'), findsOneWidget);
  });

  group('failing', () {
    testWidgets('says why and offers Retry, which loads again', (tester) async {
      var failing = true;
      odoo.on('mrp.bom.search_read', (_) {
        if (failing) throw TimeoutException('slow');
        return [row(1, 'Table')];
      });
      odoo.on('mrp.bom.search_count', (_) => 1);

      await openList(tester);
      await settle(tester);

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(
        find.text('The server took too long to answer. Please try again.'),
        findsOneWidget,
      );
      // Nothing technical on screen.
      expect(find.textContaining('Exception'), findsNothing);
      expect(find.text('Table'), findsNothing);

      failing = false;
      await tester.tap(find.text('Retry'));
      await settle(tester);

      expect(find.text('Something went wrong'), findsNothing);
      expect(find.text('Table'), findsOneWidget);
    });

    testWidgets('a failed refresh keeps the rows on screen', (tester) async {
      odoo.on('mrp.bom.search_read', (_) => [row(1, 'Table')]);
      odoo.on('mrp.bom.search_count', (_) => 1);

      final bloc = await openList(tester);
      await settle(tester);
      expect(find.text('Table'), findsOneWidget);

      odoo.on('mrp.bom.search_read', (_) => throw TimeoutException('slow'));
      bloc.add(const BomRefreshed());
      await settle(tester);

      expect(find.text('Table'), findsOneWidget);
      expect(find.text('Something went wrong'), findsNothing);
      expect((bloc.state as BomLoaded).refreshError, isNotNull);
    });
  });

  group('empty', () {
    setUp(() {
      odoo.on('mrp.bom.search_read', (_) => <dynamic>[]);
      odoo.on('mrp.bom.search_count', (_) => 0);
    });

    testWidgets('tells a manager how to create the first one', (tester) async {
      await openList(tester);
      await settle(tester);

      expect(find.text('No bills of materials yet'), findsOneWidget);
      expect(find.text('Tap + to create the first one'), findsOneWidget);
    });

    // Nothing they could tap would help, so the hint would only mislead.
    testWidgets('a manufacturing user is not told to create one', (
      tester,
    ) async {
      await openList(tester, groups: {'mrp.group_mrp_user'});
      await settle(tester);

      expect(find.text('No bills of materials yet'), findsOneWidget);
      expect(find.text('Tap + to create the first one'), findsNothing);
    });

    testWidgets('a search with no hits offers to clear the filters', (
      tester,
    ) async {
      final bloc = await openList(tester);
      await settle(tester);

      bloc.add(const BomSearchChanged('zzz'));
      await settle(tester);

      expect(find.text('No results found'), findsOneWidget);
      expect(find.text('Clear All Filters'), findsOneWidget);
    });
  });

  group('who may create', () {
    setUp(() {
      odoo.on('mrp.bom.search_read', (_) => [row(1, 'Table')]);
      odoo.on('mrp.bom.search_count', (_) => 1);
    });

    testWidgets('a manager gets the create button', (tester) async {
      await openList(tester);
      await settle(tester);

      expect(find.byKey(const ValueKey('createBom')), findsOneWidget);
    });

    // A plain manufacturing user may read bills of materials but Odoo's ACL
    // refuses every write; showing the button would only lead to an error.
    testWidgets('a manufacturing user gets none', (tester) async {
      await openList(tester, groups: {'mrp.group_mrp_user'});
      await settle(tester);

      expect(find.text('Table'), findsOneWidget);
      expect(find.byKey(const ValueKey('createBom')), findsNothing);
    });
  });

  group('coming back to the tab', () {
    setUp(() {
      odoo.on('mrp.bom.search_read', (_) => [row(1, 'Table')]);
      odoo.on('mrp.bom.search_count', (_) => 1);
    });

    testWidgets('a manager has the create button from the first frame', (
      tester,
    ) async {
      final bloc = await openList(tester);
      await settle(tester);
      expect(find.byKey(const ValueKey('createBom')), findsOneWidget);

      // Another tab, then back: the page is built again.
      await tester.pumpWidget(const SizedBox());
      final svc = service();
      await tester.pumpWidget(
        bomApp(
          bloc: bloc,
          home: Scaffold(body: BomListPage(service: svc)),
        ),
      );

      // Not after the permission check has run again: at once, so nothing pops
      // in or moves on every tab switch.
      expect(find.byKey(const ValueKey('createBom')), findsOneWidget);
      expect(find.text('Table'), findsOneWidget);
    });

    testWidgets('a plain user never sees it flash on', (tester) async {
      final bloc = await openList(tester, groups: {'mrp.group_mrp_user'});
      await settle(tester);

      await tester.pumpWidget(const SizedBox());
      final svc = service(groups: {'mrp.group_mrp_user'});
      await tester.pumpWidget(
        bomApp(
          bloc: bloc,
          home: Scaffold(body: BomListPage(service: svc)),
        ),
      );
      expect(find.byKey(const ValueKey('createBom')), findsNothing);
      await settle(tester);
      expect(find.byKey(const ValueKey('createBom')), findsNothing);
    });

    testWidgets('the rows are not replaced by a placeholder on the way', (
      tester,
    ) async {
      final bloc = await openList(tester);
      await settle(tester);

      await tester.pumpWidget(const SizedBox());
      final svc = service();
      await tester.pumpWidget(
        bomApp(
          bloc: bloc,
          home: Scaffold(body: BomListPage(service: svc)),
        ),
      );
      for (var i = 0; i < 6; i++) {
        expect(find.byType(BomListShimmer), findsNothing, reason: 'frame $i');
        expect(find.text('Table'), findsOneWidget, reason: 'frame $i');
        await tester.pump(const Duration(milliseconds: 30));
      }
    });

    test('a different account does not inherit the rights', () {
      BomService.lastCapabilities = const BomCapabilities(canManage: true);

      BomService.clearCache();

      expect(BomService.lastCapabilities, isNull);
    });
  });

  group('filter sheet', () {
    setUp(() {
      odoo.on('mrp.bom.search_read', (_) => [row(1, 'Table')]);
      odoo.on('mrp.bom.search_count', (_) => 1);
    });

    Future<double> openSheet(WidgetTester tester) async {
      // The test font is far wider than the app's, which wraps every label
      // and makes the sheet look taller than it is; scaled down it measures
      // about what a phone shows.
      tester.platformDispatcher.textScaleFactorTestValue = 0.55;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openList(tester);
      await settle(tester);
      await tester.tap(find.byIcon(Icons.filter_alt_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return tester.view.physicalSize.height / tester.view.devicePixelRatio;
    }

    // Two short sections do not need four fifths of the screen: most of the
    // sheet was empty. It is as tall as what it shows.
    testWidgets('is only as tall as its filters, and shows everything', (
      tester,
    ) async {
      final screen = await openSheet(tester);

      final height = tester.getSize(find.byType(FilterGroupWidget)).height;
      // Below the 80% cap it used to be fixed at: it follows its content.
      expect(height, lessThan(screen * 0.8 - 20));

      // The chips of the sheet (the list behind it has a Manufacture card).
      for (final text in ['Manufacture', 'Kit', 'Archived']) {
        expect(
          find.descendant(
            of: find.byType(FilterGroupWidget),
            matching: find.text(text),
          ),
          findsOneWidget,
          reason: text,
        );
      }
      // Both buttons are on screen, not pushed out of it.
      final bottom = tester.getRect(find.byType(FilterGroupWidget)).bottom;
      expect(
        tester.getRect(find.text('Apply')).bottom,
        lessThanOrEqualTo(bottom),
      );
      expect(
        tester.getRect(find.text('Clear All')).bottom,
        lessThanOrEqualTo(bottom),
      );
    });

    testWidgets('the Group By tab has room for all of its options', (
      tester,
    ) async {
      final screen = await openSheet(tester);

      await tester.tap(find.text('Group By'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final sheet = tester.getRect(find.byType(FilterGroupWidget));
      expect(sheet.height, lessThanOrEqualTo(screen * 0.8 + 1));
      for (final text in ['None', 'Product', 'BoM Type', 'Unit']) {
        final option = find.descendant(
          of: find.byType(FilterGroupWidget),
          matching: find.text(text),
        );
        expect(option, findsOneWidget, reason: text);
        // Inside the sheet, above its buttons.
        expect(
          tester.getRect(option).bottom,
          lessThan(tester.getRect(find.text('Apply')).top),
          reason: text,
        );
      }
    });

    // Odoo's search view has Manufacturing, Kit and Archived, and no more.
    testWidgets('offers only the filters Odoo has', (tester) async {
      await openSheet(tester);

      for (final text in ['Type', 'Kit', 'Status', 'Archived']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      for (final text in ['Check', 'No Components', 'No Operations']) {
        expect(find.text(text), findsNothing, reason: '$text is not in Odoo');
      }
    });

    testWidgets('a filter reaches the server and counts in the header', (
      tester,
    ) async {
      await openSheet(tester);

      await tester.tap(find.text('Archived'));
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await settle(tester);

      final call = odoo.callsTo('mrp.bom.search_read').last;
      expect((call['args'] as List).first, [
        ['active', '=', false],
      ]);
      expect(find.text('1 Active'), findsOneWidget);
    });

    testWidgets('applying a type filter still reaches the server', (
      tester,
    ) async {
      await openSheet(tester);

      await tester.tap(find.text('Kit'));
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await settle(tester);

      final call = odoo.callsTo('mrp.bom.search_read').last;
      expect((call['args'] as List).first, [
        [
          'type',
          'in',
          ['phantom'],
        ],
      ]);
    });
  });

  testWidgets('searching asks the server after a pause', (tester) async {
    odoo.on('mrp.bom.search_read', (_) => [row(1, 'Table')]);
    odoo.on('mrp.bom.search_count', (_) => 1);

    await openList(tester);
    await settle(tester);
    odoo.calls.clear();

    await tester.enterText(find.byType(TextField), 'tab');
    // Not on every keystroke: it waits for the typing to pause.
    await tester.pump(const Duration(milliseconds: 100));
    expect(odoo.callsTo('mrp.bom.search_read'), isEmpty);

    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);

    final domain =
        (odoo.callTo('mrp.bom.search_read')['args'] as List).first as List;
    expect(domain, contains(equals(['code', 'ilike', 'tab'])));
  });

  testWidgets('opening the tab again refreshes what is shown', (tester) async {
    var name = 'Table';
    odoo.on('mrp.bom.search_read', (_) => [row(1, name)]);
    odoo.on('mrp.bom.search_count', (_) => 1);

    final bloc = await openList(tester);
    await settle(tester);
    expect(find.text('Table'), findsOneWidget);

    // The tab is disposed on a switch and built again on return; the shared
    // bloc still holds the old rows.
    name = 'Desk';
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      bomApp(
        bloc: bloc,
        home: Scaffold(body: BomListPage(service: service())),
      ),
    );
    await settle(tester);

    expect(find.text('Desk'), findsOneWidget);
  });

  testWidgets('a company switch while open reloads the list', (tester) async {
    var name = 'Table';
    odoo.on('mrp.bom.search_read', (_) => [row(1, name)]);
    odoo.on('mrp.bom.search_count', (_) => 1);

    final bloc = await openList(tester);
    await settle(tester);

    name = 'Other company BoM';
    bloc.add(const BomReloaded());
    await settle(tester);

    expect(find.text('Other company BoM'), findsOneWidget);
    expect(find.text('Table'), findsNothing);
  });
}
