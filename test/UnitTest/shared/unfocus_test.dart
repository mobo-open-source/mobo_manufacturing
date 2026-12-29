import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/core/navigation/unfocus.dart';

/// Tapping outside a text field clears it, app-wide.
void main() {
  late FocusNode first;
  late FocusNode second;

  setUp(() {
    first = FocusNode();
    second = FocusNode();
  });

  tearDown(() {
    first.dispose();
    second.dispose();
  });

  Widget app({Widget? over}) => MaterialApp(
    // The same two pieces `main.dart` registers.
    builder: unfocusOnOutsideTap,
    navigatorObservers: [UnfocusNavigatorObserver()],
    home: Builder(
      builder: (context) => Scaffold(
        body: Column(
          children: [
            TextField(key: const ValueKey('first'), focusNode: first),
            TextField(key: const ValueKey('second'), focusNode: second),
            const Text('plain text'),
            const SizedBox(height: 300),
            ElevatedButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const Scaffold(body: Text('second screen')),
                ),
              ),
              child: const Text('push'),
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('a tap on empty space takes the focus off the field', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.tap(find.byKey(const ValueKey('first')));
    await tester.pump();
    expect(first.hasFocus, isTrue);

    await tester.tapAt(const Offset(400, 500));
    await tester.pump();

    expect(first.hasFocus, isFalse);
  });

  testWidgets('a tap on plain text does too', (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.byKey(const ValueKey('first')));
    await tester.pump();

    await tester.tap(find.text('plain text'));
    await tester.pump();

    expect(first.hasFocus, isFalse);
  });

  testWidgets('tapping another text field still moves the focus to it', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.tap(find.byKey(const ValueKey('first')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('second')));
    await tester.pump();

    expect(second.hasFocus, isTrue);
    expect(first.hasFocus, isFalse);
  });

  testWidgets('a tap inside the focused field keeps the focus', (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.byKey(const ValueKey('first')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('first')));
    await tester.pump();

    expect(first.hasFocus, isTrue);
  });

  testWidgets('a button still works, and does not leave the field open', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.tap(find.byKey(const ValueKey('first')));
    await tester.pump();

    await tester.tap(find.text('push'));
    await tester.pumpAndSettle();

    // The button took the tap, so the screen opened...
    expect(find.text('second screen'), findsOneWidget);
    // ...and the observer took the keyboard away from the screen beneath.
    expect(first.hasFocus, isFalse);
  });

  testWidgets('popping back does not bring the keyboard back', (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.byKey(const ValueKey('first')));
    await tester.pump();
    await tester.tap(find.text('push'));
    await tester.pumpAndSettle();

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pop();
    await tester.pumpAndSettle();

    expect(find.text('second screen'), findsNothing);
    expect(first.hasFocus, isFalse);
    expect(second.hasFocus, isFalse);
  });

  testWidgets('without the observer the field gets its focus back', (
    tester,
  ) async {
    // What the observer is for: the same app without it.
    await tester.pumpWidget(
      MaterialApp(
        builder: unfocusOnOutsideTap,
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                TextField(focusNode: first),
                ElevatedButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const Scaffold(body: Text('over')),
                    ),
                  ),
                  child: const Text('push'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.tap(find.text('push'));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    expect(first.hasFocus, isTrue);
  });

  test('the app registers both, once, at the top', () {
    final main = File('lib/main.dart').readAsStringSync();

    expect(
      'unfocusOnOutsideTap(context, child)'.allMatches(main),
      hasLength(1),
    );
    expect('UnfocusNavigatorObserver()'.allMatches(main), hasLength(1));
    // No second, hand-written copy of the handler.
    expect('primaryFocus?.unfocus()'.allMatches(main), isEmpty);
  });
}
