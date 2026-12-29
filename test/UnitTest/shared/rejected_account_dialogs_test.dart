import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/shared/widgets/access_denied_dialog.dart';
import 'package:mobo_manufacturing_app/shared/widgets/module_missing_dialog.dart';

/// The two dialogs shown when an account is refused. Their button used to say
/// "Back to Login" and only close the dialog; in the Add Account flow there is
/// no login screen to go back to, so the button names where it leads and
/// `onClose` does the navigating once the dialog is gone.
/// Records `pop` as the navigator pops a route, so a test can assert that the
/// dialog is popped *before* `onClose` runs (the order the flow relies on: the
/// caller then pops its own screens, which must not race the dialog).
class _PopOrder extends NavigatorObserver {
  final List<String> events;
  _PopOrder(this.events);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      events.add('pop');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final events = <String>[];

  setUp(events.clear);

  Future<void> open(
    WidgetTester tester,
    Future<void> Function(BuildContext context) show,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [_PopOrder(events)],
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => show(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  group('module missing dialog', () {
    testWidgets('says "Back to Login" by default and just closes', (
      tester,
    ) async {
      await open(tester, (c) => showModuleMissingDialog(c));

      expect(find.text('Module Missing'), findsOneWidget);
      expect(find.text('Back to Login'), findsOneWidget);

      await tester.tap(find.text('Back to Login'));
      await tester.pumpAndSettle();

      expect(find.text('Module Missing'), findsNothing);
    });

    testWidgets('names where it leads and runs onClose after closing', (
      tester,
    ) async {
      await open(
        tester,
        (c) => showModuleMissingDialog(
          c,
          actionLabel: 'Back to Configuration',
          onClose: () => events.add('onClose'),
        ),
      );

      expect(find.text('Back to Configuration'), findsOneWidget);
      expect(find.text('Back to Login'), findsNothing);

      await tester.tap(find.text('Back to Configuration'));
      await tester.pumpAndSettle();

      expect(find.text('Module Missing'), findsNothing);
      // The dialog is popped first, then the caller navigates.
      expect(events, ['pop', 'onClose']);
    });

    testWidgets('onClose runs exactly once', (tester) async {
      var closed = 0;
      await open(
        tester,
        (c) => showModuleMissingDialog(c, onClose: () => closed++),
      );

      await tester.tap(find.text('Back to Login'));
      await tester.pumpAndSettle();

      expect(closed, 1);
    });

    testWidgets('the system back gesture cannot dismiss it', (tester) async {
      var closed = 0;
      await open(
        tester,
        (c) => showModuleMissingDialog(c, onClose: () => closed++),
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Still there, and onClose has not been skipped: only the button leaves.
      expect(find.text('Module Missing'), findsOneWidget);
      expect(closed, 0);
    });

    testWidgets('tapping outside does not dismiss it', (tester) async {
      await open(tester, (c) => showModuleMissingDialog(c));

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      expect(find.text('Module Missing'), findsOneWidget);
    });
  });

  group('access denied dialog', () {
    testWidgets('says "Back to Login" by default and just closes', (
      tester,
    ) async {
      await open(tester, (c) => showAccessDeniedDialog(c));

      expect(find.text('Access Denied'), findsOneWidget);
      await tester.tap(find.text('Back to Login'));
      await tester.pumpAndSettle();

      expect(find.text('Access Denied'), findsNothing);
    });

    testWidgets('names where it leads and runs onClose after closing', (
      tester,
    ) async {
      await open(
        tester,
        (c) => showAccessDeniedDialog(
          c,
          actionLabel: 'Back to Configuration',
          onClose: () => events.add('onClose'),
        ),
      );

      await tester.tap(find.text('Back to Configuration'));
      await tester.pumpAndSettle();

      expect(find.text('Access Denied'), findsNothing);
      // The dialog is popped first, then the caller navigates.
      expect(events, ['pop', 'onClose']);
    });

    testWidgets('the portal-user variant keeps its title and the new button', (
      tester,
    ) async {
      var closed = 0;
      await open(
        tester,
        (c) => showAccessDeniedDialog(
          c,
          isPortalUser: true,
          actionLabel: 'Back to Configuration',
          onClose: () => closed++,
        ),
      );

      expect(find.textContaining('Portal User'), findsOneWidget);
      await tester.tap(find.text('Back to Configuration'));
      await tester.pumpAndSettle();

      expect(closed, 1);
    });

    testWidgets('the system back gesture cannot dismiss it', (tester) async {
      var closed = 0;
      await open(
        tester,
        (c) => showAccessDeniedDialog(c, onClose: () => closed++),
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('Access Denied'), findsOneWidget);
      expect(closed, 0);
    });
  });
}
