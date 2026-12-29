import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/model/bom_models.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_sections.dart';

/// The Components / Operations / By-products card, drawn like the
/// manufacturing order's.
void main() {
  const operations = [
    BomOperation(
      id: 1,
      name: 'Fr',
      workcenterId: 4,
      workcenterName: 'Assembly 1',
      durationMinutes: 360,
    ),
    BomOperation(
      id: 2,
      name: 'Paint',
      workcenterId: 5,
      workcenterName: 'Paint shop',
      durationMinutes: 45,
    ),
  ];

  /// [textScale] shrinks the text: the test font is far wider than the app's, so
  /// at full size even a card that shrinks to its text would span the screen,
  /// and a layout bug that floats it in the middle could not show.
  Widget host(Widget child, {double width = 360, double textScale = 0.3}) =>
      MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: app ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: child,
              ),
            ),
          ),
        ),
      );

  Finder card(String name) => find.ancestor(
    of: find.text('Operation: $name'),
    matching: find.byType(Container),
  );

  group('operations', () {
    // A column centres what it holds, which once left each card as wide as its
    // own text, floating in the middle of the tab.
    testWidgets('each card fills the width of the container', (tester) async {
      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Operations',
                content: BomOperationsTab(operations: operations, onAdd: () {}),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      final tabCard = tester.getRect(find.byType(BomOperationsTab));
      final first = tester.getRect(card('Fr').first);
      final second = tester.getRect(card('Paint').first);

      // Both are as wide as each other and as the tab, less its own padding.
      expect(first.width, closeTo(second.width, 0.5));
      expect(first.width, greaterThan(tabCard.width - 24));
      expect(first.left, greaterThanOrEqualTo(tabCard.left));
      expect(first.right, lessThanOrEqualTo(tabCard.right));
    });

    testWidgets('a short name does not shrink its card', (tester) async {
      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Operations',
                content: BomOperationsTab(
                  operations: operations.take(1).toList(),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      final tab = tester.getRect(find.byType(BomOperationsTab));
      final only = tester.getRect(card('Fr').first);
      expect(only.width, greaterThan(tab.width * 0.9));
    });

    testWidgets('shows the work center and the duration as HH:MM', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Operations',
                content: BomOperationsTab(operations: operations),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Operation: Fr'), findsOneWidget);
      expect(find.text('Work Center: Assembly 1'), findsOneWidget);
      expect(find.text('Expected Duration: 06:00'), findsOneWidget);
      expect(find.text('Expected Duration: 00:45'), findsOneWidget);
    });

    testWidgets('a card is tapped to edit when the tab is editable', (
      tester,
    ) async {
      int? edited;
      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Operations',
                content: BomOperationsTab(
                  operations: operations,
                  onAdd: () {},
                  onEdit: (index) => edited = index,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Operation: Paint'));
      expect(edited, 1);
    });
  });

  group('components', () {
    const components = [
      BomComponent(
        id: 1,
        productId: 21,
        productName: 'Wood',
        quantity: 4,
        uomId: 1,
        uomName: 'Units',
      ),
      BomComponent(
        id: 2,
        productId: 22,
        productName: 'Nails',
        quantity: 0.125,
        uomId: 2,
        uomName: 'Dozens',
      ),
    ];

    testWidgets('a table of product, quantity and unit', (tester) async {
      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Components',
                content: BomComponentsTab(components: components),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(DataTable), findsOneWidget);
      expect(find.text('Unit'), findsOneWidget);
      expect(find.text('Wood'), findsOneWidget);
      // Two decimals like every manufacturing order table, more where needed.
      expect(find.text('4.00'), findsOneWidget);
      expect(find.text('0.125'), findsOneWidget);
      expect(find.text('Units'), findsOneWidget);
      expect(find.text('Dozens'), findsOneWidget);
    });

    testWidgets('the table fills the width of the card', (tester) async {
      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Components',
                content: BomComponentsTab(components: components),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      final tab = tester.getRect(find.byType(BomComponentsTab));
      final table = tester.getRect(find.byType(DataTable));
      expect(table.width, greaterThan(tab.width - 30));
    });

    testWidgets('an empty tab offers its own add button, only when editable', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Components',
                content: BomComponentsTab(components: const [], onAdd: () {}),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.text('No components yet'), findsOneWidget);
      expect(find.text('Add Component'), findsOneWidget);
      // One way to add, never two: the heading's button waits for a row.
      expect(find.text('Add'), findsNothing);

      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Components',
                content: const BomComponentsTab(components: []),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.text('No components yet'), findsOneWidget);
      expect(find.text('Add Component'), findsNothing);
    });
  });

  group('tabs', () {
    testWidgets('a pill switches the content', (tester) async {
      await tester.pumpWidget(
        host(
          BomTabsCard(
            tabs: const [
              BomTab(label: 'One', content: Text('first content')),
              BomTab(label: 'Two', content: Text('second content')),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(find.text('first content'), findsOneWidget);
      expect(find.text('second content'), findsNothing);

      await tester.tap(find.text('Two'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('first content'), findsNothing);
      expect(find.text('second content'), findsOneWidget);
    });

    testWidgets('nothing is drawn without tabs', (tester) async {
      await tester.pumpWidget(host(const BomTabsCard(tabs: [])));
      await tester.pump();
      expect(find.byType(Container), findsNothing);
    });
  });
}
