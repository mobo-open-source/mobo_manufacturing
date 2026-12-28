import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/core/navigation/flow_navigation.dart';

/// Leaving the Add Account flow: Configuration → server address → credentials
/// (→ 2FA code). A refused account pops back to Configuration in one go.
void main() {
  late GlobalKey<NavigatorState> navigator;
  final contexts = <String, BuildContext>{};

  Widget page(String name) => Builder(
    builder: (context) {
      contexts[name] = context;
      return Scaffold(body: Text(name));
    },
  );

  Future<void> push(WidgetTester tester, String name) async {
    navigator.currentState!.push(MaterialPageRoute(builder: (_) => page(name)));
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester) async {
    navigator = GlobalKey<NavigatorState>();
    contexts.clear();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: page('configuration')),
    );
  }

  testWidgets('credentials screen: two pops land on Configuration', (
    tester,
  ) async {
    await start(tester);
    await push(tester, 'server address');
    await push(tester, 'credentials');

    popFlowScreens(contexts['credentials']!, 2);
    await tester.pumpAndSettle();

    expect(find.text('configuration'), findsOneWidget);
    expect(find.text('server address'), findsNothing);
    expect(find.text('credentials'), findsNothing);
  });

  testWidgets('2FA code screen: three pops land on Configuration', (
    tester,
  ) async {
    await start(tester);
    await push(tester, 'server address');
    await push(tester, 'credentials');
    await push(tester, 'code');

    popFlowScreens(contexts['code']!, 3);
    await tester.pumpAndSettle();

    expect(find.text('configuration'), findsOneWidget);
  });

  testWidgets('stops at the bottom screen instead of popping past it', (
    tester,
  ) async {
    await start(tester);
    await push(tester, 'server address');

    // Asked for more pops than there are routes to give.
    popFlowScreens(contexts['server address']!, 5);
    await tester.pumpAndSettle();

    expect(find.text('configuration'), findsOneWidget);
    expect(navigator.currentState!.canPop(), isFalse);
  });

  testWidgets('does nothing on a lone screen', (tester) async {
    await start(tester);

    popFlowScreens(contexts['configuration']!, 2);
    await tester.pumpAndSettle();

    expect(find.text('configuration'), findsOneWidget);
  });

  testWidgets('popping zero screens leaves the stack alone', (tester) async {
    await start(tester);
    await push(tester, 'server address');

    popFlowScreens(contexts['server address']!, 0);
    await tester.pumpAndSettle();

    expect(find.text('server address'), findsOneWidget);
  });
}
