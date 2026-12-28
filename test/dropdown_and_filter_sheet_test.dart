import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/edit_dropdown_field.dart';
import 'package:mobo_manufacturing_app/shared/widgets/filter_group_widget.dart';
import 'package:mobo_manufacturing_app/shared/widgets/filters/filter_widgets.dart';
import 'package:mobo_manufacturing_app/shared/widgets/mobo/mobo_loader.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(height: 700, child: child)),
);

void main() {
  group('EditDropdownField', () {
    final items = [
      {'id': 1, 'name': 'Steel Sheet'},
      {'id': 2, 'name': 'Bolt'},
    ];

    testWidgets('shows the label and the italic hint when nothing is picked', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Product',
            items: items,
            isFieldEdit: true,
            onChanged: (_) {},
          ),
        ),
      );

      expect(find.text('Product'), findsOneWidget);
      expect(find.text('Select Product'), findsOneWidget);
    });

    group('onSearch', () {
      late List<String> asked;

      Future<void> pump(
        WidgetTester tester,
        Future<List<Map<String, dynamic>>> Function(String) answer,
      ) async {
        asked = [];
        await tester.pumpWidget(
          _wrap(
            EditDropdownField(
              fieldName: 'Product',
              items: items,
              isFieldEdit: true,
              onSearch: (query) {
                asked.add(query);
                return answer(query);
              },
              onChanged: (_) {},
            ),
          ),
        );
        await tester.tap(find.byType(TextField));
        await tester.pump();
      }

      testWidgets('adds what only the server has, once', (tester) async {
        await pump(
          tester,
          (_) async => [
            {'id': 2, 'name': 'Bolt'},
            {'id': 900, 'name': 'Bolt M8'},
          ],
        );
        expect(asked, isEmpty, reason: 'opening the list is not a search');

        await tester.enterText(find.byType(TextField), 'bolt');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(asked, ['bolt']);
        expect(find.text('Bolt M8'), findsOneWidget);
        expect(find.text('Bolt'), findsOneWidget);
        expect(find.text('Steel Sheet'), findsNothing);
      });

      testWidgets('asks once, for the last text typed', (tester) async {
        await pump(tester, (_) async => []);

        for (final text in ['b', 'bo', 'bol']) {
          await tester.enterText(find.byType(TextField), text);
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pump(const Duration(milliseconds: 400));

        expect(asked, ['bol']);
      });

      testWidgets('shows what the device has when it fails', (tester) async {
        await pump(tester, (_) async => throw Exception('offline'));

        await tester.enterText(find.byType(TextField), 'bolt');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(find.text('Bolt'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('marks required fields with an asterisk', (tester) async {
      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Lot/Serial Number',
            items: items,
            isRequired: true,
            isFieldEdit: true,
            onChanged: (_) {},
          ),
        ),
      );

      // RichText renders label + ' *' as one span.
      final richText = tester.widget<RichText>(find.byType(RichText).first);
      expect(richText.text.toPlainText(), 'Lot/Serial Number *');
    });

    testWidgets('idNotNameShow hides the built-in label', (tester) async {
      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Product',
            idNotNameShow: true,
            items: items,
            isFieldEdit: true,
            onChanged: (_) {},
          ),
        ),
      );

      // Only the hint carries the name now.
      expect(find.text('Product'), findsNothing);
      expect(find.text('Select Product'), findsOneWidget);
    });

    testWidgets('picking an option reports it back', (tester) async {
      Map<String, dynamic>? picked;

      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Product',
            items: items,
            isFieldEdit: true,
            onChanged: (value) => picked = value,
          ),
        ),
      );

      await tester.tap(find.text('Select Product'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bolt').last);
      await tester.pumpAndSettle();

      expect(picked?['id'], 2);
    });

    testWidgets('renders the selected value, resolved through the item list', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Product',
            items: items,
            // Only the id matters — the label comes from `items`.
            value: const {'id': 1, 'name': 'stale name'},
            isFieldEdit: true,
            onChanged: (_) {},
          ),
        ),
      );

      expect(find.text('Steel Sheet'), findsOneWidget);
      expect(find.text('stale name'), findsNothing);
    });

    testWidgets('prefers display_name over name', (tester) async {
      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Product',
            items: const [
              {'id': 1, 'name': 'raw', 'display_name': '[SKU] Steel Sheet'},
            ],
            value: const {'id': 1},
            isFieldEdit: true,
            onChanged: (_) {},
          ),
        ),
      );

      expect(find.text('[SKU] Steel Sheet'), findsOneWidget);
    });

    testWidgets('shows a spinner and disables the field while loading', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Lot/Serial Number',
            items: const [],
            isFieldEdit: true,
            isLoading: true,
            onChanged: (_) {},
          ),
        ),
      );

      // The app's one loader (MoboLoader replaces CircularProgressIndicator).
      expect(find.byType(MoboLoader), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(find.text('Loading…'), findsOneWidget);
    });

    testWidgets('surfaces a validation message', (tester) async {
      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Lot/Serial Number',
            items: items,
            isFieldEdit: true,
            errorText: 'Please select a lot/serial number.',
            onChanged: (_) {},
          ),
        ),
      );

      expect(find.text('Please select a lot/serial number.'), findsOneWidget);
    });

    testWidgets('adds a subtitle line per option when asked', (tester) async {
      await tester.pumpWidget(
        _wrap(
          EditDropdownField(
            fieldName: 'Lot/Serial Number',
            items: const [
              {'id': 1, 'name': 'LOT-0001'},
            ],
            isFieldEdit: true,
            onChanged: (_) {},
            itemSubtitleBuilder: (item, isDark) => const Text('On hand: 5'),
          ),
        ),
      );

      await tester.tap(find.text('Select Lot/Serial Number'));
      await tester.pumpAndSettle();

      expect(find.text('LOT-0001'), findsWidgets);
      expect(find.text('On hand: 5'), findsOneWidget);
    });
  });

  group('FilterGroupWidget', () {
    const filterSections = {
      "Status": {"Draft": "draft", "Done": "done"},
      "Scheduling": {"Late": "late"},
    };
    const groupSections = {
      "None": {"value": null},
      "Product": {"value": "product"},
    };

    Widget sheet({
      required List<String> tempFilters,
      String? tempGroupBy,
      void Function(String?)? onGroupByChanged,
      VoidCallback? onClear,
      VoidCallback? onSubmit,
    }) => _wrap(
      StatefulBuilder(
        builder: (context, setDialogState) => FilterGroupWidget(
          title: 'Scrap',
          setDialogState: setDialogState,
          filterMap: filterSections,
          groupMap: groupSections,
          tempFilters: tempFilters,
          tempGroupBy: tempGroupBy,
          onGroupByChanged: onGroupByChanged ?? (_) {},
          onDateUnitChanged: (_) {},
          onClear: onClear ?? () {},
          onSubmit: onSubmit ?? () {},
        ),
      ),
    );

    testWidgets('renders one chip row per section, plus both tabs', (
      tester,
    ) async {
      await tester.pumpWidget(sheet(tempFilters: []));
      await tester.pumpAndSettle();

      expect(find.text('Filter & Group By'), findsOneWidget);
      expect(find.text('Filter'), findsOneWidget);
      expect(find.text('Group By'), findsOneWidget);
      // Section headings.
      expect(find.text('Status'), findsOneWidget);
      expect(find.text('Scheduling'), findsOneWidget);
      // Chips.
      expect(find.widgetWithText(FilterOptionChip, 'Draft'), findsOneWidget);
      expect(find.widgetWithText(FilterOptionChip, 'Late'), findsOneWidget);
      // Nothing selected → no summary.
      expect(find.text('Active Filters'), findsNothing);
    });

    testWidgets('selecting a chip adds it and lists it under Active Filters', (
      tester,
    ) async {
      final tempFilters = <String>[];
      await tester.pumpWidget(sheet(tempFilters: tempFilters));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilterOptionChip, 'Draft'));
      await tester.pumpAndSettle();

      expect(tempFilters, ['draft']);
      expect(find.text('Active Filters'), findsOneWidget);
      // The option itself, and its removable chip in Active Filters.
      expect(find.text('Draft'), findsNWidgets(2));
      expect(
        tester
            .widget<FilterOptionChip>(
              find.widgetWithText(FilterOptionChip, 'Draft'),
            )
            .selected,
        isTrue,
      );
    });

    testWidgets('an Active Filters chip removes that one filter', (
      tester,
    ) async {
      final tempFilters = <String>['draft', 'done', 'late'];
      await tester.pumpWidget(sheet(tempFilters: tempFilters));
      await tester.pumpAndSettle();

      final active = find.byType(ActivatedFilterList);
      expect(
        find.descendant(of: active, matching: find.text('Done')),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(of: active, matching: find.text('Done')),
      );
      await tester.pumpAndSettle();

      expect(tempFilters, ['draft', 'late']);
      expect(
        find.descendant(of: active, matching: find.text('Done')),
        findsNothing,
      );
    });

    testWidgets('the Group By tab lists options and reports the choice', (
      tester,
    ) async {
      String? chosen = 'unset';
      await tester.pumpWidget(
        sheet(tempFilters: [], onGroupByChanged: (value) => chosen = value),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Group By'));
      await tester.pumpAndSettle();

      expect(find.text('Group Scrap by'), findsOneWidget);
      expect(find.text('None'), findsOneWidget);

      await tester.tap(find.text('Product'));
      await tester.pumpAndSettle();

      expect(chosen, 'product');
    });

    testWidgets('None reports a null grouping', (tester) async {
      String? chosen = 'unset';
      await tester.pumpWidget(
        sheet(
          tempFilters: [],
          tempGroupBy: 'product',
          onGroupByChanged: (value) => chosen = value,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Group By'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('None'));
      await tester.pumpAndSettle();

      expect(chosen, isNull);
    });

    testWidgets('Clear All and Apply fire their callbacks', (tester) async {
      var cleared = 0;
      var applied = 0;

      await tester.pumpWidget(
        sheet(
          tempFilters: [],
          onClear: () => cleared++,
          onSubmit: () => applied++,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Clear All'));
      await tester.pump();
      await tester.tap(find.text('Apply'));
      await tester.pump();

      expect(cleared, 1);
      expect(applied, 1);
    });
  });
}
