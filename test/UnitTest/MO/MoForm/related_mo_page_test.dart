import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/pages/related_mo_page.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/mo_quantity_dialog.dart';

Widget _app(Widget home, {bool dark = false}) => MaterialApp(
  theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
  home: home,
);

void main() {
  group('Child MO / Source MO / Backorders page', () {
    testWidgets('lists the orders Odoo points at, starred ones marked', (
      tester,
    ) async {
      String? askedMethod;
      await tester.pumpWidget(
        _app(
          RelatedMoPage(
            title: "Backorder MO's",
            moId: 17,
            method: 'action_view_mrp_production_backorders',
            loader: (moId, method) async {
              askedMethod = method;
              return [
                {
                  'id': 7,
                  'name': 'WH/MO/00017-001',
                  'state': 'done',
                  'product_id': [3, '[FURN_9666] Table'],
                  'product_qty': 1.0,
                  'product_uom_id': [1, 'Units'],
                  'priority': '1',
                },
                {
                  'id': 8,
                  'name': 'WH/MO/00017-002',
                  'state': 'confirmed',
                  'product_id': [3, '[FURN_9666] Table'],
                  'product_qty': 2.0,
                  'product_uom_id': [1, 'Units'],
                  'priority': '0',
                },
              ];
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(askedMethod, 'action_view_mrp_production_backorders');
      expect(find.text("Backorder MO's"), findsOneWidget);
      expect(find.text('WH/MO/00017-001'), findsOneWidget);
      expect(find.text('WH/MO/00017-002'), findsOneWidget);
      expect(find.text('To Produce: 2.00 Units'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets("shows Odoo's message when the orders cannot be read", (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          RelatedMoPage(
            title: 'Child MO',
            moId: 1,
            method: 'action_view_mrp_production_childs',
            loader: (_, _) async => throw Exception('Access Denied'),
          ),
          dark: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Access Denied'), findsOneWidget);
    });
  });

  group('Quantity dialog', () {
    Future<double?> open(WidgetTester tester, {bool readOnly = false}) async {
      double? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showMoQuantityDialog(
                    context,
                    title: 'Produce',
                    message: 'How much to produce now.',
                    confirmLabel: 'PRODUCE',
                    initial: 3,
                    unit: 'Units',
                    readOnly: readOnly,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('offers what is left and returns what was typed', (
      tester,
    ) async {
      double? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showMoQuantityDialog(
                    context,
                    title: 'Produce',
                    message: 'How much to produce now.',
                    confirmLabel: 'PRODUCE',
                    initial: 3,
                    unit: 'Units',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('3'), findsOneWidget);
      expect(find.text('Quantity (Units)'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '2');
      await tester.pump();
      await tester.tap(find.text('PRODUCE'));
      await tester.pumpAndSettle();

      expect(result, 2);
    });

    testWidgets('will not take zero', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), '0');
      await tester.pump();

      expect(find.text('The quantity must be greater than 0'), findsOneWidget);
      final button = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.text('PRODUCE'),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(button.onPressed, isNull);
    });
  });
}
