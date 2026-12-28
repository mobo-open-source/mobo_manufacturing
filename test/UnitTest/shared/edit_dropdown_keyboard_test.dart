import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/edit_dropdown_field.dart';

const _screen = Size(400, 800);
const _keyboard = 300.0;

final _items = [
  for (var i = 1; i <= 14; i++) {'id': i, 'name': 'Product $i'},
];

/// A phone, with the field [top] logical pixels from the top of the screen.
Future<void> _open(
  WidgetTester tester, {
  required double top,
  double keyboard = _keyboard,
  bool keyboardFirst = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _screen;
  addTearDown(tester.view.reset);
  if (keyboardFirst) {
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  }

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Positioned(
              top: top,
              left: 16,
              right: 16,
              child: EditDropdownField(
                fieldName: 'Product',
                idNotNameShow: true,
                items: _items,
                isFieldEdit: true,
                onChanged: (_) {},
              ),
            ),
          ],
        ),
      ),
    ),
  );

  await tester.tap(find.byType(TextField));
  await tester.pump();
  // The keyboard arrives after the field has the focus, as it does on a phone.
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Rect _list(WidgetTester tester) => tester.getRect(find.byType(ListView));

void main() {
  group('EditDropdownField results list', () {
    testWidgets('with room below it opens down and stays above the keyboard', (
      tester,
    ) async {
      await _open(tester, top: 100);

      final field = tester.getRect(find.byType(TextField));
      final list = _list(tester);
      expect(list.top, greaterThanOrEqualTo(field.bottom));
      expect(list.bottom, lessThanOrEqualTo(_screen.height - _keyboard));
      expect(tester.takeException(), isNull);
    });

    testWidgets('squeezed by the keyboard, it scrolls instead of hiding', (
      tester,
    ) async {
      await _open(tester, top: 200);

      // 14 rows are far taller than what is left, so the rest is scrolled to.
      final list = _list(tester);
      expect(list.bottom, lessThanOrEqualTo(_screen.height - _keyboard));
      expect(find.text('Product 14'), findsNothing);
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pump();
      expect(find.text('Product 14'), findsOneWidget);
      expect(
        tester.getRect(find.text('Product 14')).bottom,
        lessThanOrEqualTo(_screen.height - _keyboard),
      );
    });

    testWidgets('a field just above the keyboard opens upward', (tester) async {
      await _open(tester, top: 420);

      final field = tester.getRect(find.byType(TextField));
      final list = _list(tester);
      expect(list.bottom, lessThanOrEqualTo(field.top));
      expect(list.top, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the keyboard already being up gives the same result', (
      tester,
    ) async {
      await _open(tester, top: 420, keyboardFirst: true);

      final field = tester.getRect(find.byType(TextField));
      expect(_list(tester).bottom, lessThanOrEqualTo(field.top));
    });

    testWidgets('with no keyboard it keeps its usual height, below', (
      tester,
    ) async {
      await _open(tester, top: 100, keyboard: 0);

      final list = _list(tester);
      expect(list.height, lessThanOrEqualTo(320));
      expect(list.height, greaterThan(250));
      expect(
        list.top,
        greaterThanOrEqualTo(tester.getRect(find.byType(TextField)).bottom),
      );
    });
  });
}
