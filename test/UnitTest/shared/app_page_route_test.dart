import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mobo_manufacturing_app/core/security/biometric_service.dart';
import 'package:mobo_manufacturing_app/shared/navigation/app_page_route.dart';

void main() {
  Widget app({required Route<void> Function() route}) => MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(route()),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );

  Widget page({bool holdWhileEditing = false}) => PopScope(
    canPop: !holdWhileEditing,
    child: const Scaffold(body: Center(child: Text('Opened page'))),
  );

  Future<void> swipeBack(WidgetTester tester) async {
    final gesture = await tester.startGesture(const Offset(5, 300));
    await gesture.moveBy(const Offset(400, 0));
    await gesture.up();
    await tester.pumpAndSettle();
  }

  group('iOS', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    testWidgets('a swipe from the left edge closes the page', (tester) async {
      await tester.pumpWidget(
        app(route: () => AppPageRoute<void>(builder: (_) => page())),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Opened page'), findsOneWidget);

      await swipeBack(tester);

      expect(find.text('Opened page'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('also with Reduce motion on', (tester) async {
      await tester.pumpWidget(
        app(
          route: () =>
              AppPageRoute<void>(builder: (_) => page(), reduceMotion: true),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await swipeBack(tester);

      expect(find.text('Opened page'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('not while the page holds itself (unsaved edits)', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          route: () =>
              AppPageRoute<void>(builder: (_) => page(holdWhileEditing: true)),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await swipeBack(tester);

      expect(find.text('Opened page'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  testWidgets('elsewhere it fades in, as before', (tester) async {
    await tester.pumpWidget(
      app(route: () => AppPageRoute<void>(builder: (_) => page())),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.ancestor(
        of: find.text('Opened page'),
        matching: find.byType(FadeTransition),
      ),
      findsWidgets,
    );
    await tester.pumpAndSettle();
  });

  group('App Lock names the biometric it uses', () {
    test('Face ID and Touch ID on iOS', () {
      expect(
        BiometricService.describeBiometrics([BiometricType.face], apple: true),
        'Face ID',
      );
      expect(
        BiometricService.describeBiometrics([
          BiometricType.fingerprint,
        ], apple: true),
        'Touch ID',
      );
    });

    test('the fingerprint on Android, nothing without a biometric', () {
      expect(
        BiometricService.describeBiometrics([
          BiometricType.strong,
          BiometricType.fingerprint,
        ], apple: false),
        'your fingerprint',
      );
      expect(BiometricService.describeBiometrics([], apple: false), isNull);
    });
  });
}
