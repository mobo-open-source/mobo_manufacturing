import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_bloc.dart';
import 'package:mobo_manufacturing_app/BoM/pages/bom_detail_page.dart';
import 'package:mobo_manufacturing_app/BoM/pages/bom_form_page.dart';
import 'package:mobo_manufacturing_app/BoM/pages/bom_list_page.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_state_view.dart';

import 'bom_fixtures.dart';
import 'bom_harness.dart';

/// An error — or an empty list — is shown in the middle of the screen and does
/// not scroll.
void main() {
  Widget host(Widget child, {Size size = const Size(400, 600)}) => MaterialApp(
    theme: ThemeData(splashFactory: NoSplash.splashFactory),
    home: Scaffold(
      body: Center(
        child: SizedBox(width: size.width, height: size.height, child: child),
      ),
    ),
  );

  Finder scrollables() => find.descendant(
    of: find.byType(BomStateView),
    matching: find.byType(Scrollable),
  );

  group('BomStateView', () {
    testWidgets('sits in the middle of the space it is given', (tester) async {
      await tester.pumpWidget(
        host(BomStateView.error(message: 'Nope.', onAction: () {})),
      );
      await tester.pump();

      final view = tester.getRect(find.byType(BomStateView));
      final title = tester.getCenter(find.text('Something went wrong'));
      final button = tester.getCenter(find.text('Retry'));

      // Everything is on the view's own centre line, and inside it.
      expect(title.dx, closeTo(view.center.dx, 1));
      expect(button.dx, closeTo(view.center.dx, 1));
      expect(title.dy, greaterThan(view.top));
      expect(button.dy, lessThan(view.bottom));
      expect(scrollables(), findsNothing);
    });

    testWidgets('has nothing to scroll', (tester) async {
      await tester.pumpWidget(
        host(BomStateView.error(message: 'Nope.', onAction: () {})),
      );
      await tester.pump();

      expect(scrollables(), findsNothing);
      expect(find.byType(SingleChildScrollView), findsNothing);
    });

    // Small spaces (a landscape phone, a large text size) scale it down
    // rather than overflow or scroll.
    testWidgets('scales down to fit a small space', (tester) async {
      await tester.pumpWidget(
        host(
          BomStateView.error(
            message:
                'The server took too long to answer. Please try again. ' * 4,
            onAction: () {},
          ),
          size: const Size(260, 180),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(scrollables(), findsNothing);
      final box = tester.getRect(find.byType(BomStateView));
      expect(box.height, 180);
      // Everything stayed inside it.
      expect(
        tester.getRect(find.text('Retry')).bottom,
        lessThanOrEqualTo(box.bottom + 0.5),
      );
    });

    testWidgets('the button calls back', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        host(BomStateView.error(message: 'Nope.', onAction: () => retried++)),
      );
      await tester.pump();

      await tester.tap(find.text('Retry'));
      expect(retried, 1);
    });

    testWidgets('an empty view shows its message and one action', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          BomStateView.empty(
            title: 'No bills of materials yet',
            message: 'Tap + to create the first one',
            actionLabel: 'Refresh',
            onAction: () {},
          ),
        ),
      );
      await tester.pump();

      expect(find.text('No bills of materials yet'), findsOneWidget);
      expect(find.text('Tap + to create the first one'), findsOneWidget);
      expect(find.text('Refresh'), findsOneWidget);
    });

    testWidgets('an empty view without an action has no button', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(const BomStateView.empty(title: 'Nothing here')),
      );
      await tester.pump();

      expect(find.byType(OutlinedButton), findsNothing);
    });

    testWidgets('reads in the dark theme', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(
            body: BomStateView.error(message: 'Nope.', onAction: () {}),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Nope.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('on each screen', () {
    late FakeOdoo odoo;

    setUp(() {
      BomService.clearCache();
      odoo = FakeOdoo();
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.search_read', (_) => throw TimeoutException('slow'));
    });

    BomService service() => serviceFor(
      odoo,
      server: 'state-${DateTime.now().microsecondsSinceEpoch}',
      groups: const {'mrp.group_mrp_manager'},
    );

    testWidgets('the list shows a failure in the middle, without scrolling', (
      tester,
    ) async {
      usePhoneScreen(tester);
      final svc = service();
      final bloc = BomBloc(svc);
      addTearDown(bloc.close);

      await tester.pumpWidget(
        bomApp(
          bloc: bloc,
          home: Scaffold(body: BomListPage(service: svc)),
        ),
      );
      await settle(tester);

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(scrollables(), findsNothing);
      // Between the search header and the bottom of the screen — not pushed
      // down to the foot of it.
      final dy = tester.getCenter(find.text('Something went wrong')).dy;
      final height =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(dy, greaterThan(height * 0.35));
      expect(dy, lessThan(height * 0.85));
    });

    testWidgets('an empty list is in the middle too', (tester) async {
      odoo.on('mrp.bom.search_read', (_) => <dynamic>[]);
      odoo.on('mrp.bom.search_count', (_) => 0);
      usePhoneScreen(tester);
      final svc = service();
      final bloc = BomBloc(svc);
      addTearDown(bloc.close);

      await tester.pumpWidget(
        bomApp(
          bloc: bloc,
          home: Scaffold(body: BomListPage(service: svc)),
        ),
      );
      await settle(tester);

      expect(find.text('No bills of materials yet'), findsOneWidget);
      expect(scrollables(), findsNothing);
    });

    testWidgets('the detail screen shows a failure in the middle', (
      tester,
    ) async {
      usePhoneScreen(tester);
      await tester.pumpWidget(
        bomApp(home: BomDetailPage(bomId: 7, service: service())),
      );
      await settle(tester);

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(scrollables(), findsNothing);
    });

    testWidgets('the form shows a failure in the middle', (tester) async {
      odoo.on('mrp.bom.fields_get', (_) => throw TimeoutException('slow'));
      usePhoneScreen(tester);
      await tester.pumpWidget(bomApp(home: BomFormPage(service: service())));
      await settle(tester);

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(scrollables(), findsNothing);
    });
  });
}
