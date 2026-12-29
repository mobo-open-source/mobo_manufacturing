import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/core/navigation/global_keys.dart';
import 'package:mobo_manufacturing_app/shared/widgets/list_kanban_header_widget.dart';

/// A list page: the shared header on top, plus buttons that cover it with each
/// kind of route the real list pages open.
class _Harness extends StatelessWidget {
  final Widget field;
  const _Harness({required this.field});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          field,
          Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const _DetailPage()),
                  ),
                  child: const Text('push page'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      fullscreenDialog: true,
                      builder: (_) => const _DetailPage(),
                    ),
                  ),
                  child: const Text('push fullscreen'),
                ),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(content: Text('dialog')),
                  ),
                  child: const Text('open dialog'),
                ),
                TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (_) => const SizedBox(height: 100),
                  ),
                  child: const Text('open sheet'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailPage extends StatelessWidget {
  const _DetailPage();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('detail'));
}

Widget _header(
  TextEditingController controller, {
  ValueChanged<String>? onChanged,
}) => ListKanbanHeaderWidget(
  title: 'Manufacturing Orders',
  controller: controller,
  onChanged: onChanged,
  selectedFilters: const [],
  currentPageCount: '1-1',
  totalCount: '1',
  displayedCount: 1,
  currentPage: 1,
  onNext: () {},
  onPrevious: () {},
);

bool _searchHasFocus(WidgetTester tester) =>
    tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;

/// Focus the search box, cover it with [open], pop back, and report whether it
/// grabbed focus again.
Future<bool> _focusedAfterReturn(
  WidgetTester tester,
  Widget field,
  String open,
) async {
  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [routeObserver],
      home: _Harness(field: field),
    ),
  );
  await tester.tap(find.byType(TextField));
  await tester.pump();
  expect(_searchHasFocus(tester), isTrue, reason: 'precondition: focused');

  await tester.tap(find.text(open));
  await tester.pumpAndSettle();

  // Back — a page pops, a dialog / sheet is dismissed.
  Navigator.of(tester.element(find.byType(Scaffold).first)).pop();
  await tester.pumpAndSettle();

  return _searchHasFocus(tester);
}

Widget _app(Widget header) => MaterialApp(home: Scaffold(body: header));

void main() {
  group('search field clear button', () {
    testWidgets('only shows while there is text to clear', (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(_app(_header(controller)));

      expect(find.byTooltip('Clear search'), findsNothing);

      await tester.enterText(find.byType(TextField), 'drawer');
      await tester.pump();
      expect(find.byTooltip('Clear search'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(find.byTooltip('Clear search'), findsNothing);
    });

    testWidgets('empties the field and reports the cleared search', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'drawer');
      final reported = <String>[];
      await tester.pumpWidget(
        _app(_header(controller, onChanged: reported.add)),
      );

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();

      expect(controller.text, isEmpty);
      // `controller.clear()` doesn't fire `onChanged`, so the list would stay
      // on the old results if the button didn't report it itself.
      expect(reported, ['']);
      expect(find.byTooltip('Clear search'), findsNothing);
    });

    testWidgets('lets listeners on the controller see the clear', (
      tester,
    ) async {
      // Scrap and Work Orders search through a controller listener rather than
      // `onChanged`.
      final controller = TextEditingController(text: 'drawer');
      var seen = 'unset';
      controller.addListener(() => seen = controller.text);
      await tester.pumpWidget(_app(_header(controller)));

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();

      expect(seen, isEmpty);
    });

    testWidgets('works without a caller-supplied controller', (tester) async {
      await tester.pumpWidget(
        _app(
          ListKanbanHeaderWidget(
            title: 'Scrap',
            selectedFilters: const [],
            currentPageCount: '1-1',
            totalCount: '1',
            displayedCount: 1,
            currentPage: 1,
            onNext: () {},
            onPrevious: () {},
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), 'abc');
      await tester.pump();
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();

      expect(find.text('abc'), findsNothing);
      expect(find.byTooltip('Clear search'), findsNothing);
    });
  });

  group('search field focus on return', () {
    testWidgets('control — a plain TextField is re-focused after a page pops', (
      tester,
    ) async {
      final refocused = await _focusedAfterReturn(
        tester,
        TextField(controller: TextEditingController()),
        'push page',
      );
      // If this ever stops being true the other tests prove nothing.
      expect(refocused, isTrue);
    });

    for (final open in [
      'push page',
      'push fullscreen',
      'open dialog',
      'open sheet',
    ]) {
      testWidgets('is not focused again after "$open" is dismissed', (
        tester,
      ) async {
        final controller = TextEditingController(text: 'abc');
        final refocused = await _focusedAfterReturn(
          tester,
          _header(controller),
          open,
        );
        expect(refocused, isFalse);
      });
    }
  });
}
