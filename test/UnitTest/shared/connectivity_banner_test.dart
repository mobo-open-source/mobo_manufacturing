import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/connectivity_banner.dart';

/// The offline strip, and the callback a failed screen uses to load again by
/// itself when the connection comes back.
void main() {
  late StreamController<List<ConnectivityResult>> changes;

  setUp(() => changes = StreamController<List<ConnectivityResult>>.broadcast());
  tearDown(() => changes.close());

  Widget app({
    required List<ConnectivityResult> startingWith,
    VoidCallback? onReconnected,
  }) => MaterialApp(
    home: Scaffold(
      body: ConnectivityBanner(
        changes: changes.stream,
        check: () async => startingWith,
        onReconnected: onReconnected,
        child: const Center(child: Text('content')),
      ),
    ),
  );

  final banner = find.byKey(const ValueKey('offlineBanner'));

  testWidgets('shows nothing while online', (tester) async {
    await tester.pumpWidget(app(startingWith: [ConnectivityResult.wifi]));
    await tester.pump();

    expect(banner, findsNothing);
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets('shows the strip when the device starts offline', (tester) async {
    await tester.pumpWidget(app(startingWith: [ConnectivityResult.none]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(banner, findsOneWidget);
    expect(find.text('No internet connection'), findsOneWidget);
    // The screen under it is still there, just pushed down.
    expect(find.text('content'), findsOneWidget);
  });

  testWidgets('shows and hides the strip as the connection changes', (
    tester,
  ) async {
    await tester.pumpWidget(app(startingWith: [ConnectivityResult.wifi]));
    await tester.pump();

    changes.add([ConnectivityResult.none]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(banner, findsOneWidget);

    changes.add([ConnectivityResult.mobile]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(banner, findsNothing);
  });

  testWidgets('calls onReconnected once when the connection returns', (
    tester,
  ) async {
    var reconnected = 0;
    await tester.pumpWidget(
      app(
        startingWith: [ConnectivityResult.wifi],
        onReconnected: () => reconnected++,
      ),
    );
    await tester.pump();

    // Online → online (wifi to mobile) is not a reconnection.
    changes.add([ConnectivityResult.mobile]);
    await tester.pump();
    expect(reconnected, 0);

    changes.add([ConnectivityResult.none]);
    await tester.pump();
    expect(reconnected, 0, reason: 'going offline is not a reconnection');

    changes.add([ConnectivityResult.wifi]);
    await tester.pump();
    expect(reconnected, 1);

    // The same answer again does nothing.
    changes.add([ConnectivityResult.wifi]);
    await tester.pump();
    expect(reconnected, 1);
  });

  testWidgets('starting offline then coming online reconnects', (tester) async {
    var reconnected = 0;
    await tester.pumpWidget(
      app(
        startingWith: [ConnectivityResult.none],
        onReconnected: () => reconnected++,
      ),
    );
    await tester.pump();

    changes.add([ConnectivityResult.wifi]);
    await tester.pump();

    expect(reconnected, 1);
  });

  // An empty answer means the plugin could not tell — not that there is no
  // network — so it must not lock the screen behind a warning.
  testWidgets('an empty answer is not offline', (tester) async {
    await tester.pumpWidget(app(startingWith: const []));
    await tester.pump();

    expect(banner, findsNothing);
  });

  testWidgets('a connection that has both wifi and none is online', (
    tester,
  ) async {
    expect(
      isOffline([ConnectivityResult.none, ConnectivityResult.wifi]),
      isFalse,
    );
    expect(isOffline([ConnectivityResult.none]), isTrue);
    expect(isOffline(const []), isFalse);
  });

  testWidgets('does not fail when the platform has no connectivity plugin', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectivityBanner(
            changes: changes.stream,
            check: () async => throw StateError('no plugin'),
            child: const Text('content'),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('content'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
