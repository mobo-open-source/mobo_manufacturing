import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/WorkCenters/model/work_center_models.dart';
import 'package:mobo_manufacturing_app/WorkCenters/widgets/work_center_capacity_table.dart';

const _rows = [
  WorkCenterCapacity(
    id: 1,
    productId: 10,
    productName: 'Corner Desk Left Sit With A Very Long Product Name',
    uomName: 'Units',
    capacity: 4,
    timeStart: 90,
    timeStop: 5,
  ),
  WorkCenterCapacity(id: 2, capacity: 12.5),
];

Future<void> _pump(
  WidgetTester tester, {
  List<WorkCenterCapacity> rows = _rows,
  ValueChanged<int>? onEdit,
  VoidCallback? onAdd,
  String? problem,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 740);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: WorkCenterCapacityTable(
            capacities: rows,
            onAdd: onAdd,
            onEdit: onEdit,
            problem: problem,
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('WorkCenterCapacityTable on a narrow phone', () {
    testWidgets('lays out without overflow and scrolls sideways', (
      tester,
    ) async {
      await _pump(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(DataTable), findsOneWidget);
      // The title carries the row count after it.
      expect(find.textContaining('Product Capacities'), findsOneWidget);
    });

    testWidgets('shows each value in its own column', (tester) async {
      await _pump(tester);

      expect(find.text('4.00'), findsOneWidget);
      expect(find.text('12.50'), findsOneWidget);
      expect(find.text('1 h 30 min'), findsOneWidget);
      expect(find.text('5 min'), findsOneWidget);
      // No unit and no times: a dash, and zero minutes.
      expect(find.text('-'), findsOneWidget);
      expect(find.text('0 min'), findsNWidgets(2));
      expect(find.text('All Products'), findsOneWidget);
    });

    testWidgets('read-only: no Add button and rows do nothing', (tester) async {
      await _pump(tester);

      expect(find.byKey(const ValueKey('addCapacity')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('capacityRow-1')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('editable: a tap on any cell of a row edits that row', (
      tester,
    ) async {
      final edited = <int>[];
      await _pump(tester, onAdd: () {}, onEdit: edited.add);

      await tester.tap(find.byKey(const ValueKey('capacityRow-1')));
      await tester.pump();
      // Further along the row than a phone shows: scroll it into view first.
      await tester.ensureVisible(find.text('4.00'));
      await tester.pump();
      await tester.tap(find.text('4.00'));
      await tester.pump();

      expect(edited, [1, 0]);
    });

    testWidgets('a problem is shown under the table', (tester) async {
      await _pump(tester, problem: 'Pick a product');

      expect(find.text('Pick a product'), findsOneWidget);
    });

    testWidgets('empty: read-only just says so, editable offers Add', (
      tester,
    ) async {
      await _pump(tester, rows: const []);
      expect(find.byType(DataTable), findsNothing);
      expect(find.text('No specific capacity'), findsOneWidget);
      expect(find.byKey(const ValueKey('addCapacity')), findsNothing);

      var added = 0;
      await _pump(tester, rows: const [], onAdd: () => added++);
      await tester.tap(find.byKey(const ValueKey('addCapacity')));
      await tester.pump();
      expect(added, 1);
      expect(tester.takeException(), isNull);
    });
  });
}
