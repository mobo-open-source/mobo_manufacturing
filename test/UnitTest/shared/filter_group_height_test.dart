import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/filter_group_widget.dart';

/// The Filter & Group By sheet is as tall as what it shows, up to 80% of the
/// screen — for every list that uses it, whatever its filters and groups.
void main() {
  // A 360 x 800 phone.
  const screenHeight = 800.0;

  void usePhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, screenHeight * 3);
    tester.view.devicePixelRatio = 3;
    // The test font is far wider than the app's, which wraps every label and
    // makes everything look taller than it is; scaled down it measures about
    // what a phone shows.
    tester.platformDispatcher.textScaleFactorTestValue = 0.55;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
  }

  /// A sheet with [sections] filter sections of [chips] chips each, and the
  /// given group options.
  Widget sheet({
    int sections = 2,
    int chips = 2,
    int groups = 3,
    double maxHeightFactor = 0.8,
    Map<String, Map<String, dynamic>>? groupMap,
    Map<String, String>? dateUnits,
    List<String>? filters,
    String? groupBy,
    void Function(String?)? onGroupByChanged,
  }) {
    final tempFilters = filters ?? <String>[];
    return MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: StatefulBuilder(
            builder: (context, setState) => FilterGroupWidget(
              title: 'Things',
              setDialogState: setState,
              filterMap: {
                for (var s = 0; s < sections; s++)
                  'Section $s': {
                    for (var c = 0; c < chips; c++) 'Filter $s.$c': 'f$s.$c',
                  },
              },
              groupMap:
                  groupMap ??
                  {
                    'None': {'value': null},
                    for (var g = 0; g < groups; g++)
                      'Group $g': {
                        'value': 'g$g',
                        'description': 'Cluster things by group $g',
                      },
                  },
              dateUnits: dateUnits,
              tempFilters: tempFilters,
              tempGroupBy: groupBy,
              onGroupByChanged: onGroupByChanged ?? (_) {},
              onDateUnitChanged: (_) {},
              onClear: () {},
              onSubmit: () {},
              maxHeightFactor: maxHeightFactor,
            ),
          ),
        ),
      ),
    );
  }

  Finder theSheet() => find.byType(FilterGroupWidget);

  double heightOf(WidgetTester tester) => tester.getSize(theSheet()).height;

  Future<void> openGroupBy(WidgetTester tester) async {
    await tester.tap(find.text('Group By'));
    await tester.pump();
    // The tab switch and the height animation.
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openFilter(WidgetTester tester) async {
    await tester.tap(find.text('Filter').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('height follows the content', () {
    testWidgets('a short list of filters gets a short sheet', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(sheet());
      await tester.pump();

      // Most of the screen was empty at the old fixed 80%.
      expect(heightOf(tester), lessThan(screenHeight * 0.55));
      expect(heightOf(tester), greaterThan(150));
    });

    testWidgets('more filters make it taller', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(sheet(sections: 1));
      await tester.pump();
      final small = heightOf(tester);

      await tester.pumpWidget(sheet(sections: 4));
      await tester.pump();
      // The sheet glides to its new size.
      await tester.pump(const Duration(milliseconds: 400));
      final big = heightOf(tester);

      expect(big, greaterThan(small));
    });

    testWidgets('is never taller than the limit, and scrolls beyond it', (
      tester,
    ) async {
      usePhone(tester);
      await tester.pumpWidget(sheet(sections: 40));
      await tester.pump();

      expect(heightOf(tester), closeTo(screenHeight * 0.8, 1));

      // The last section is out of sight until the list is scrolled: below
      // the part of the sheet that shows.
      expect(
        tester.getRect(find.text('Section 39')).top,
        greaterThan(tester.getRect(theSheet()).bottom),
      );
      await tester.scrollUntilVisible(
        find.text('Section 39'),
        200,
        scrollable: find
            .descendant(of: theSheet(), matching: find.byType(Scrollable))
            .first,
      );
      expect(find.text('Section 39'), findsOneWidget);
    });

    testWidgets('the limit is a parameter', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(sheet(sections: 40, maxHeightFactor: 0.5));
      await tester.pump();

      expect(heightOf(tester), closeTo(screenHeight * 0.5, 1));
    });

    testWidgets('both buttons stay on screen, at the bottom of the sheet', (
      tester,
    ) async {
      usePhone(tester);
      for (final sections in [1, 3, 40]) {
        await tester.pumpWidget(sheet(sections: sections));
        await tester.pump();

        final bottom = tester.getRect(theSheet()).bottom;
        expect(
          tester.getRect(find.text('Apply')).bottom,
          lessThanOrEqualTo(bottom),
          reason: '$sections sections',
        );
        expect(
          tester.getRect(find.text('Clear All')).bottom,
          lessThanOrEqualTo(bottom),
          reason: '$sections sections',
        );
      }
    });
  });

  group('the Group By tab', () {
    testWidgets('has the height of its own options', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(sheet(sections: 1, groups: 6));
      await tester.pump();
      final filterTab = heightOf(tester);

      await openGroupBy(tester);
      final groupTab = heightOf(tester);

      // Six options with a description each need more than one short section.
      expect(groupTab, greaterThan(filterTab));
      expect(groupTab, lessThanOrEqualTo(screenHeight * 0.8 + 1));

      // And back again: the sheet shrinks with the tab.
      await openFilter(tester);
      expect(heightOf(tester), closeTo(filterTab, 1));
    });

    testWidgets('shows every option when they fit', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(sheet(groups: 4));
      await tester.pump();
      await openGroupBy(tester);

      final apply = tester.getRect(find.text('Apply'));
      for (final label in [
        'None',
        'Group 0',
        'Group 1',
        'Group 2',
        'Group 3',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
        // In the sheet, above its buttons, not scrolled away.
        expect(
          tester.getRect(find.text(label)).bottom,
          lessThan(apply.top),
          reason: label,
        );
      }
    });

    testWidgets('reports the option chosen, and None reports null', (
      tester,
    ) async {
      usePhone(tester);
      final chosen = <String?>[];
      await tester.pumpWidget(sheet(onGroupByChanged: chosen.add));
      await tester.pump();
      await openGroupBy(tester);

      await tester.tap(find.text('Group 1'));
      await tester.pump();
      await tester.tap(find.text('None'));
      await tester.pump();

      expect(chosen, ['g1', null]);
    });

    // The manufacturing orders group by a date with a day/week/month choice
    // that appears under the option once it is picked: the sheet grows to show
    // it instead of hiding it.
    testWidgets('date units appear under the option and the sheet grows', (
      tester,
    ) async {
      usePhone(tester);
      await tester.pumpWidget(
        sheet(
          groupMap: const {
            'None': {'value': null},
            'Start Date': {'value': 'date_start', 'hasUnits': true},
            'Status': {'value': 'state'},
          },
          dateUnits: const {'Day': 'day', 'Week': 'week', 'Month': 'month'},
          groupBy: 'date_start',
        ),
      );
      await tester.pump();
      await openGroupBy(tester);

      for (final unit in ['Day', 'Week', 'Month']) {
        expect(find.text(unit), findsOneWidget, reason: unit);
      }
      expect(heightOf(tester), lessThanOrEqualTo(screenHeight * 0.8 + 1));
    });

    testWidgets('with no groups it says so', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(sheet(groupMap: const {}));
      await tester.pump();
      await openGroupBy(tester);

      expect(find.text('No groups found for Things'), findsOneWidget);
    });
  });

  group('the Filter tab', () {
    testWidgets('selecting a chip updates the active filters', (tester) async {
      usePhone(tester);
      final filters = <String>[];
      await tester.pumpWidget(sheet(filters: filters));
      await tester.pump();

      await tester.tap(find.text('Filter 0.1'));
      await tester.pump();

      expect(filters, ['f0.1']);
      expect(find.text('Active Filters'), findsOneWidget);
    });

    // The "Active Filters" summary appears above the chips, making the tab
    // taller: the sheet follows.
    testWidgets('the active filters row grows the sheet', (tester) async {
      usePhone(tester);
      final filters = <String>[];
      await tester.pumpWidget(sheet(filters: filters));
      await tester.pump();
      final before = heightOf(tester);

      await tester.tap(find.text('Filter 0.0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(heightOf(tester), greaterThan(before));
    });
  });
}
