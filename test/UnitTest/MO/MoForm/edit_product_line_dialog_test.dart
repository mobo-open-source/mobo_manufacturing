import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/edit_product_line_dialog.dart';
import 'package:mobo_manufacturing_app/shared/widgets/confirmation_dialog_widget.dart';

/// Edit Product Line has a close (x) at the right of its heading, like the
/// other MO dialogs, so it can be dismissed without saving or deleting.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  var saved = 0;
  var deleted = 0;

  /// What Odoo answers to a save or a delete: null, or why it refuses.
  String? refusal;

  setUp(() {
    saved = 0;
    deleted = 0;
    refusal = null;
  });

  Future<void> openDialog(WidgetTester tester, {bool dark = false}) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        // The default InkSparkle splash needs a shader the test engine
        // cannot load.
        theme: ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
          splashFactory: NoSplash.splashFactory,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => EditProductLineDialog(
                    product: StockMove(
                      id: 1,
                      productId: [1, 'Bolt'],
                      toConsume: 1,
                      quantity: 0,
                      picked: false,
                    ),
                    index: 0,
                    products: [Product(id: 1, name: 'Bolt')],
                    isDraft: true,
                    onSave: (_, _, _, _) async {
                      saved++;
                      return refusal;
                    },
                    onDelete: () async {
                      deleted++;
                      return refusal;
                    },
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// The heading's close button. The product field has an x of its own (its
  /// "Clear"), so it is found by its tooltip.
  Finder closeButton() => find.byTooltip('Close');

  testWidgets('shows a close icon at the right of the heading', (tester) async {
    await openDialog(tester);

    final title = tester.getRect(find.text('Edit Product Line'));
    final close = tester.getRect(find.byTooltip('Close'));
    final dialog = tester.getRect(find.byType(AlertDialog));

    expect(find.byTooltip('Close'), findsOneWidget);
    // The heading takes the room the icon leaves, so they meet but never
    // overlap.
    expect(close.left, greaterThanOrEqualTo(title.right));
    expect(close.right, lessThanOrEqualTo(dialog.right));
    // Level with the heading, not above or below it.
    expect((close.center.dy - title.center.dy).abs(), lessThan(2));
  });

  testWidgets('is the same size as the close icon of the other MO dialogs', (
    tester,
  ) async {
    await openDialog(tester);

    expect(tester.getSize(find.byTooltip('Close')), const Size(28, 28));
  });

  testWidgets('closes the dialog without saving or deleting', (tester) async {
    await openDialog(tester);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(saved, 0);
    expect(deleted, 0);
  });

  testWidgets('is there in the dark theme too', (tester) async {
    await openDialog(tester, dark: true);

    expect(closeButton(), findsOneWidget);
    final icon = tester.widget<Icon>(
      find.descendant(of: closeButton(), matching: find.byType(Icon)),
    );
    expect(icon.color, Colors.white54);
  });

  testWidgets('the title still fits next to it on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openDialog(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Edit Product Line'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
  });

  group('Delete', () {
    /// The button of the question on top of the dialog.
    Finder confirmButton() => find.descendant(
      of: find.byType(ConfirmationDialogWidget),
      matching: find.text('Delete'),
    );

    testWidgets('asks first, naming the component', (tester) async {
      await openDialog(tester);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Delete Component?'), findsOneWidget);
      expect(
        find.text('Bolt will be removed from this manufacturing order.'),
        findsOneWidget,
      );
      expect(deleted, 0);
    });

    testWidgets('cancelling deletes nothing and keeps the dialog', (
      tester,
    ) async {
      await openDialog(tester);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(deleted, 0);
      expect(find.text('Delete Component?'), findsNothing);
      expect(find.text('Edit Product Line'), findsOneWidget);
    });

    testWidgets('confirming deletes the line and closes the dialog', (
      tester,
    ) async {
      await openDialog(tester);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();

      expect(deleted, 1);
      expect(find.text('Edit Product Line'), findsNothing);
    });

    testWidgets('a refusal is shown in the dialog, which stays open', (
      tester,
    ) async {
      refusal = 'You can only delete draft or cancelled moves.';
      await openDialog(tester);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();

      expect(deleted, 1);
      expect(find.text('Delete Component?'), findsNothing);
      expect(find.text('Edit Product Line'), findsOneWidget);
      expect(
        find.text('You can only delete draft or cancelled moves.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Save', () {
    /// The second text field: the product picker holds the first.
    Finder toConsume() => find.byType(TextField).last;

    testWidgets('closes the dialog once it went through', (tester) async {
      await openDialog(tester);
      await tester.enterText(toConsume(), '7');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(saved, 1);
      expect(find.text('Edit Product Line'), findsNothing);
    });

    testWidgets('a refusal keeps what was entered, and can be retried', (
      tester,
    ) async {
      refusal = 'The quantity is not allowed.';
      await openDialog(tester);
      await tester.enterText(toConsume(), '7');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('The quantity is not allowed.'), findsOneWidget);
      expect(tester.widget<TextField>(toConsume()).controller!.text, '7');

      refusal = null;
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saved, 2);
      expect(find.text('Edit Product Line'), findsNothing);
    });
  });
}
