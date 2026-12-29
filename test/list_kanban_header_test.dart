import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/custom_kanban_board.dart';
import 'package:mobo_manufacturing_app/shared/widgets/custom_kanban_tile.dart';
import 'package:mobo_manufacturing_app/shared/widgets/list_kanban_header_widget.dart';
import 'package:mobo_manufacturing_app/shared/widgets/filters/filter_widgets.dart';
import 'package:mobo_manufacturing_app/shared/widgets/mobo/mobo_loader.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(height: 700, child: child)),
);

void main() {
  /// The prev/next arrows of the pagination.
  Finder arrows() => find.byWidgetPredicate(
    (w) =>
        w is HugeIcon &&
        (w.icon == HugeIcons.strokeRoundedArrowLeft01 ||
            w.icon == HugeIcons.strokeRoundedArrowRight01),
  );

  group('ListKanbanHeaderWidget', () {
    testWidgets('fits a phone with every control on, as mobo Event does', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      // The test font draws every glyph as wide as it is tall, about twice
      // the app's; scaled down it measures about what a phone shows.
      tester.platformDispatcher.textScaleFactorTestValue = 0.55;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        _wrap(
          ListKanbanHeaderWidget(
            title: 'Manufacturing Orders',
            selectedFilters: const ['to_do', 'draft'],
            selectedGroupBy: 'product',
            groupMap: const {'Product': 'product'},
            viewOptions: const [
              ViewOption(value: 'list', label: 'List', icon: Icons.menu),
              ViewOption(
                value: 'kanban',
                label: 'Kanban',
                icon: Icons.view_kanban,
              ),
            ],
            selectedView: 'list',
            sortOptions: const [
              ViewOption(value: '', label: 'Default', icon: Icons.sort),
              ViewOption(value: 'x', label: 'Latest', icon: Icons.sort),
            ],
            currentPageCount: '41-80',
            totalCount: '120',
            displayedCount: 80,
            currentPage: 2,
            onNext: () {},
            onPrevious: () {},
          ),
        ),
      );

      // Both pills are there at their own height, and nothing overflows.
      expect(find.byType(ActiveFiltersPill), findsOneWidget);
      expect(find.byType(GroupByPill), findsOneWidget);
      // Every control on and a paged list: no room for the group's name, so
      // its pill keeps just the icon and says the name in its tooltip.
      expect(find.byTooltip('Grouped by Product'), findsOneWidget);
      expect(tester.getSize(find.byType(ActiveFiltersPill)).height, 36);
      expect(tester.getSize(find.byType(GroupByPill)).height, 36);
      // One line: the pills, the sort button, the view and the counter with
      // its arrows side by side, nothing past the screen's edge.
      final pills = tester.getRect(find.byType(ActiveFiltersPill));
      final counter = tester.getRect(find.text('41-80 / 120'));
      expect((counter.center.dy - pills.center.dy).abs(), lessThan(1));
      expect(counter.right, lessThanOrEqualTo(360));
      expect(arrows(), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows no spinner while a page loads, only idle arrows', (
      tester,
    ) async {
      var nextTaps = 0;
      await tester.pumpWidget(
        _wrap(
          ListKanbanHeaderWidget(
            title: 'Bill of Materials',
            selectedFilters: const [],
            currentPageCount: '1-40',
            totalCount: '120',
            displayedCount: 40,
            currentPage: 1,
            isPaginationLoading: true,
            onNext: () => nextTaps++,
            onPrevious: () {},
          ),
        ),
      );

      // The pager keeps its place; no loader takes it over.
      expect(find.byType(MoboLoader), findsNothing);
      expect(find.text('1-40 / 120'), findsOneWidget);
      expect(arrows(), findsNWidgets(2));
      // A second tap can't start another load while one is running.
      await tester.tap(find.byTooltip('Next page'));
      expect(nextTaps, 0);
    });

    testWidgets('shows nothing in the pager slot on a first load', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          ListKanbanHeaderWidget(
            title: 'Bill of Materials',
            selectedFilters: const [],
            currentPageCount: '0',
            totalCount: '0',
            displayedCount: 0,
            currentPage: 1,
            isPaginationLoading: true,
            onNext: () {},
            onPrevious: () {},
          ),
        ),
      );

      expect(find.text('No filters applied'), findsOneWidget);
      expect(find.byType(MoboLoader), findsNothing);
      expect(find.byType(PaginationCounterPill), findsNothing);
      expect(arrows(), findsNothing);
    });

    testWidgets('the Active pill is the same size alone as beside the group', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 0.55;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      Widget header({String? groupBy}) => _wrap(
        ListKanbanHeaderWidget(
          title: 'Manufacturing Orders',
          selectedFilters: const ['to_do'],
          selectedGroupBy: groupBy,
          groupMap: const {'Product': 'product'},
          currentPageCount: '1-19',
          totalCount: '19',
          displayedCount: 19,
          currentPage: 1,
          onNext: () {},
          onPrevious: () {},
        ),
      );

      await tester.pumpWidget(header());
      final alone = tester.getSize(find.byType(ActiveFiltersPill));

      await tester.pumpWidget(header(groupBy: 'product'));
      final together = tester.getSize(find.byType(ActiveFiltersPill));
      // A one-page list, as in the screenshot: the group's name in full, on
      // the same line as the controls.
      expect(find.text('Product'), findsOneWidget);
      expect(find.byTooltip('Grouped by Product'), findsNothing);
      expect(
        (tester.getCenter(find.text('Product')).dy -
                tester.getCenter(find.text('1-19 / 19')).dy)
            .abs(),
        lessThan(1),
      );
      expect(tester.takeException(), isNull);

      expect(together, alone);
      expect(alone.height, 36);
      // Alone, it shares its line with the controls.
      expect(
        (tester.getCenter(find.text('1-19 / 19')).dy -
                tester.getCenter(find.byType(ActiveFiltersPill)).dy)
            .abs(),
        lessThan(1),
      );
    });

    testWidgets('shows the search hint, count pill and both nav arrows', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          ListKanbanHeaderWidget(
            title: 'Manufacturing Orders',
            selectedFilters: const [],
            currentPageCount: '41-80',
            totalCount: '120',
            displayedCount: 80,
            currentPage: 2,
            onNext: () {},
            onPrevious: () {},
          ),
        ),
      );

      expect(find.text('Search by Manufacturing Orders'), findsOneWidget);
      expect(find.text('No filters applied'), findsOneWidget);
      expect(find.text('41-80 / 120'), findsOneWidget);
      // Page 2 of 3 → both arrows are present.
      expect(arrows(), findsNWidgets(2));
    });

    testWidgets('renders a chip per active filter and for the grouping', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          ListKanbanHeaderWidget(
            title: 'Scrap',
            selectedFilters: const ['done', 'draft'],
            selectedGroupBy: 'product',
            groupMap: const {'Product': 'product', 'Status': 'status'},
            currentPageCount: '1-2',
            totalCount: '2',
            displayedCount: 2,
            currentPage: 1,
            onNext: () {},
            onPrevious: () {},
          ),
        ),
      );

      expect(find.text('2 Active'), findsOneWidget);
      // Group chip is labelled through groupMap, not the raw technical name.
      expect(find.text('Product'), findsOneWidget);
      expect(find.text('No filters applied'), findsNothing);
    });

    testWidgets('hides the nav arrows on a single full page', (tester) async {
      await tester.pumpWidget(
        _wrap(
          ListKanbanHeaderWidget(
            title: 'Work Orders',
            selectedFilters: const [],
            currentPageCount: '1-3',
            totalCount: '3',
            displayedCount: 3,
            currentPage: 1,
            onNext: () {},
            onPrevious: () {},
          ),
        ),
      );

      expect(find.text('1-3 / 3'), findsOneWidget);
      expect(arrows(), findsNothing);
    });

    testWidgets('swaps the view and reports the new value', (tester) async {
      String? picked;

      await tester.pumpWidget(
        _wrap(
          ListKanbanHeaderWidget(
            title: 'Manufacturing Orders',
            selectedFilters: const [],
            currentPageCount: '1-1',
            totalCount: '1',
            displayedCount: 1,
            currentPage: 1,
            viewOptions: const [
              ViewOption(value: 'list', label: 'List', icon: Icons.menu),
              ViewOption(
                value: 'kanban',
                label: 'Kanban',
                icon: Icons.view_kanban,
              ),
            ],
            selectedView: 'list',
            onViewChanged: (value) => picked = value,
            onNext: () {},
            onPrevious: () {},
          ),
        ),
      );

      // The button shows the active view's icon and name, as mobo Event's;
      // the menu names every view.
      expect(find.text('List'), findsOneWidget);

      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kanban').last);
      await tester.pumpAndSettle();

      expect(picked, 'kanban');
    });

    testWidgets('opens the filter sheet from the filter button', (
      tester,
    ) async {
      var taps = 0;

      await tester.pumpWidget(
        _wrap(
          ListKanbanHeaderWidget(
            title: 'Scrap',
            selectedFilters: const [],
            currentPageCount: '0',
            totalCount: '0',
            displayedCount: 0,
            currentPage: 1,
            onPressed: () => taps++,
            onNext: () {},
            onPrevious: () {},
          ),
        ),
      );

      // mobo Event's funnel.
      await tester.tap(find.byIcon(Icons.filter_alt_outlined));
      await tester.pump();

      expect(taps, 1);
    });
  });

  group('CustomKanbanBoard', () {
    final stages = [
      {'id': 1, 'name': 'Draft'},
      {'id': 2, 'name': 'Done'},
    ];
    final data = [
      {'id': 10, 'stage': 1, 'label': 'MO/001'},
      {'id': 11, 'stage': 1, 'label': 'MO/002'},
      {'id': 12, 'stage': 2, 'label': 'MO/003'},
    ];

    Widget board({
      void Function(Map<String, dynamic>, int, String)? onReorder,
    }) => _wrap(
      CustomKanbanBoard<Map<String, dynamic>>(
        data: data,
        stages: stages,
        getStageId: (item) => item['stage'] as int,
        getStageName: (item) => item['stage'] == 1 ? 'Draft' : 'Done',
        onReorder: onReorder,
        itemBuilder: (item) =>
            CustomKanbanTile(child: Text(item['label'] as String)),
      ),
    );

    testWidgets('lays every item out under its own column', (tester) async {
      await tester.pumpWidget(board());
      await tester.pumpAndSettle();

      // Default header shows the name and the item count.
      expect(find.text('Draft (2)'), findsOneWidget);
      expect(find.text('Done (1)'), findsOneWidget);
      expect(find.text('MO/001'), findsOneWidget);
      expect(find.text('MO/003'), findsOneWidget);
    });

    testWidgets('is not draggable without a reorder callback', (tester) async {
      await tester.pumpWidget(board());
      await tester.pumpAndSettle();

      expect(
        find.byType(LongPressDraggable<Map<String, dynamic>>),
        findsNothing,
      );
      expect(find.byType(DragTarget<Map<String, dynamic>>), findsNothing);
    });

    testWidgets('becomes draggable once a reorder callback is given', (
      tester,
    ) async {
      await tester.pumpWidget(board(onReorder: (_, __, ___) {}));
      await tester.pumpAndSettle();

      expect(
        find.byType(LongPressDraggable<Map<String, dynamic>>),
        findsNWidgets(3),
      );
      expect(find.byType(DragTarget<Map<String, dynamic>>), findsNWidgets(2));
    });

    testWidgets('uses headerBuilder when provided', (tester) async {
      await tester.pumpWidget(
        _wrap(
          CustomKanbanBoard<Map<String, dynamic>>(
            data: data,
            stages: stages,
            getStageId: (item) => item['stage'] as int,
            getStageName: (item) => item['stage'] == 1 ? 'Draft' : 'Done',
            headerBuilder: (id, name, items) => Text('$name • ${items.length}'),
            itemBuilder: (item) =>
                CustomKanbanTile(child: Text(item['label'] as String)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Draft • 2'), findsOneWidget);
      expect(find.text('Draft (2)'), findsNothing);
    });
  });

  group('CustomKanbanTile', () {
    testWidgets('shows the footer and the corner menu when supplied', (
      tester,
    ) async {
      String? selected;

      await tester.pumpWidget(
        _wrap(
          CustomKanbanTile(
            footer: const Text('footer'),
            menuItems: const [
              PopupMenuItem<String>(value: 'edit', child: Text('Edit')),
            ],
            onSelected: (value) => selected = value,
            child: const Text('body'),
          ),
        ),
      );

      expect(find.text('body'), findsOneWidget);
      expect(find.text('footer'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      expect(selected, 'edit');
    });

    testWidgets('hides the menu when there are no items', (tester) async {
      await tester.pumpWidget(
        _wrap(const CustomKanbanTile(child: Text('body'))),
      );

      expect(find.byIcon(Icons.more_vert), findsNothing);
    });
  });
}
