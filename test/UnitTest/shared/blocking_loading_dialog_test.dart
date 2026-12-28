import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/saving_overlay.dart';

/// The blocking wait of an account switch: a progress bar, closed exactly once.
void main() {
  late VoidCallback close;

  /// A screen with a button that opens the dialog, and a second screen under it
  /// to tell a dialog being closed from a screen being popped.
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => close = showBlockingLoadingDialog(
                  context,
                  message: 'Switching account',
                  hint: 'Loading your data…',
                ),
                child: const Text('switch'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('switch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('shows a progress bar, with the message for a screen reader', (
    tester,
  ) async {
    await open(tester);

    // A bar across the top, no dialog; the words are for a screen reader.
    expect(find.byType(SavingProgressBar), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(
      find.bySemanticsLabel('Switching account. Loading your data…'),
      findsOneWidget,
    );
  });

  testWidgets('cannot be dismissed by tapping outside it', (tester) async {
    await open(tester);

    await tester.tapAt(const Offset(2, 2));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(SavingProgressBar), findsOneWidget);
  });

  testWidgets('cannot be dismissed by going back', (tester) async {
    await open(tester);

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    await navigator.maybePop();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(SavingProgressBar), findsOneWidget);
  });

  testWidgets('blocks what is under it', (tester) async {
    await open(tester);

    await tester.tap(find.text('switch'), warnIfMissed: false);
    await tester.pump();

    // Still one bar: the button behind the barrier was not reached.
    expect(find.byType(SavingProgressBar), findsOneWidget);
  });

  testWidgets('the callback closes it', (tester) async {
    await open(tester);

    close();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(SavingProgressBar), findsNothing);
    expect(find.text('switch'), findsOneWidget);
  });

  testWidgets('closing twice does not pop the screen underneath', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (inner) => Scaffold(
                      body: Center(
                        child: ElevatedButton(
                          onPressed: () => close = showBlockingLoadingDialog(
                            inner,
                            message: 'Switching account',
                          ),
                          child: const Text('go'),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text('first'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('first'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('go'));
    await tester.pump(const Duration(milliseconds: 300));

    // Each way out of a switch calls it; a second call must be harmless.
    close();
    close();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('go'), findsOneWidget);
    expect(find.text('first'), findsNothing); // still on the second screen
  });

  testWidgets('closes even after the screen that opened it is gone', (
    tester,
  ) async {
    await open(tester);

    // The screen is replaced, as a switch ends by doing.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('new dashboard')),
      ),
    );
    await tester.pump();
    close();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(SavingProgressBar), findsNothing);
  });

  testWidgets('in the dark theme the bar stays Mobo, with no dialog', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => close = showBlockingLoadingDialog(
                context,
                message: 'Switching account',
              ),
              child: const Text('switch'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('switch'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(Dialog), findsNothing);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.color, const Color(0xFFC03355));
  });
}
