import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/safe_scaffold.dart';

/// A 3-button / gesture bar the size Android reports on an edge-to-edge screen.
const _navBar = EdgeInsets.only(bottom: 48);

Widget _app(Widget child) => MaterialApp(
  home: MediaQuery(
    data: const MediaQueryData(
      size: Size(400, 800),
      padding: _navBar,
      viewPadding: _navBar,
    ),
    child: child,
  ),
);

/// The test surface is 800x600 unless told otherwise; the heights below are
/// for a phone.
void _phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 800);
  addTearDown(tester.view.reset);
}

void main() {
  group('SafeScaffold', () {
    testWidgets('keeps the body above the system navigation bar', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(const SafeScaffold(body: SizedBox.expand(key: ValueKey('body')))),
      );

      final bottom = tester.getBottomLeft(find.byKey(const ValueKey('body')));
      expect(bottom.dy, 800 - 48);
    });

    testWidgets('a plain Scaffold body runs under the bar', (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(const Scaffold(body: SizedBox.expand(key: ValueKey('body')))),
      );

      final bottom = tester.getBottomLeft(find.byKey(const ValueKey('body')));
      expect(bottom.dy, 800);
    });

    testWidgets('does not move a body that has a bottom bar', (tester) async {
      _phone(tester);
      await tester.pumpWidget(
        _app(
          const SafeScaffold(
            body: SizedBox.expand(key: ValueKey('body')),
            bottomNavigationBar: SizedBox(key: ValueKey('bar'), height: 70),
          ),
        ),
      );

      // The bar sits on the screen edge; the body ends where the bar starts,
      // with no second gap added by the wrapper.
      final bar = tester.getTopLeft(find.byKey(const ValueKey('bar')));
      final body = tester.getBottomLeft(find.byKey(const ValueKey('body')));
      expect(body.dy, bar.dy);
    });

    testWidgets('leaves the top to the app bar', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              padding: EdgeInsets.only(top: 30),
              viewPadding: EdgeInsets.only(top: 30),
            ),
            child: const SafeScaffold(
              body: SizedBox.expand(key: ValueKey('body')),
            ),
          ),
        ),
      );

      final top = tester.getTopLeft(find.byKey(const ValueKey('body')));
      expect(top.dy, 0);
    });
  });
}
