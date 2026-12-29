import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/detail_row_widget.dart';

Widget _row({
  DateTime? selected,
  DateTime? first,
  DateTime? last,
  ValueChanged<DateTime>? onChanged,
}) => MaterialApp(
  theme: ThemeData(splashFactory: NoSplash.splashFactory),
  home: Scaffold(
    body: DetailRowWidget(
      label: 'End Date',
      value: selected == null ? '' : '${selected.day}',
      selectedDate: selected,
      firstDate: first,
      lastDate: last,
      isEditable: true,
      isEditing: true,
      moItem: const {'date_finished': null},
      billOfMaterial: const [],
      products: const [],
      users: const [],
      onEndDateChanged: onChanged,
    ),
  ),
);

/// The End Date row must not offer a day on or before the scheduled date.
void main() {
  Future<DatePickerDialog> openPicker(WidgetTester tester) async {
    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();
    return tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
  }

  testWidgets('the picker offers only the days it is given', (tester) async {
    await tester.pumpWidget(
      _row(
        selected: DateTime(2026, 11, 28),
        first: DateTime(2026, 11, 27),
        last: DateTime(2026, 12, 15),
      ),
    );

    final picker = await openPicker(tester);

    expect(picker.firstDate, DateTime(2026, 11, 27));
    expect(picker.lastDate, DateTime(2026, 12, 15));
  });

  testWidgets('it opens on the first allowed day when the pick is before it', (
    tester,
  ) async {
    await tester.pumpWidget(
      _row(selected: DateTime(2026, 11, 25), first: DateTime(2026, 11, 27)),
    );

    final picker = await openPicker(tester);

    expect(picker.initialDate, DateTime(2026, 11, 27));
  });

  testWidgets('without bounds it keeps its old range', (tester) async {
    await tester.pumpWidget(_row(selected: DateTime(2026, 11, 28)));

    final picker = await openPicker(tester);

    expect(picker.firstDate, DateTime(2000));
    expect(picker.lastDate, DateTime(2100));
  });
}
