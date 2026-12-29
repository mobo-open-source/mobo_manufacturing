import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/detail_row_widget.dart';

Widget _row({
  required String value,
  VoidCallback? onCleared,
  ValueChanged<DateTime>? onChanged,
}) {
  return MaterialApp(
    // The default InkSparkle splash needs a shader the test engine can't load.
    theme: ThemeData(splashFactory: NoSplash.splashFactory),
    home: Scaffold(
      body: DetailRowWidget(
        label: 'Scheduled Date',
        value: value,
        isEditable: true,
        isEditing: true,
        moItem: const {'date_start': null},
        billOfMaterial: const [],
        products: const [],
        users: const [],
        onScheduleDateChanged: onChanged,
        onScheduleDateCleared: onCleared,
      ),
    ),
  );
}

void main() {
  group('DetailRowWidget date clear button', () {
    testWidgets('shows a clear button once a date is set and fires it', (
      tester,
    ) async {
      var cleared = 0;
      await tester.pumpWidget(
        _row(value: '13/10/2026', onCleared: () => cleared++),
      );

      expect(find.byIcon(Icons.close), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();

      expect(cleared, 1);
    });

    testWidgets('clearing does not also open the date picker', (tester) async {
      await tester.pumpWidget(_row(value: '13/10/2026', onCleared: () {}));

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.byType(DatePickerDialog), findsNothing);
    });

    testWidgets('no clear button while the date is empty', (tester) async {
      await tester.pumpWidget(_row(value: '', onCleared: () {}));

      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.text('Select Date'), findsWidgets);
    });

    testWidgets('no clear button when the screen does not allow clearing', (
      tester,
    ) async {
      await tester.pumpWidget(_row(value: '13/10/2026'));

      expect(find.byIcon(Icons.close), findsNothing);
    });

    testWidgets('tapping the field itself still opens the picker', (
      tester,
    ) async {
      await tester.pumpWidget(_row(value: '13/10/2026', onCleared: () {}));

      await tester.tap(find.text('13/10/2026'));
      await tester.pumpAndSettle();

      expect(find.byType(DatePickerDialog), findsOneWidget);
    });
  });
}
