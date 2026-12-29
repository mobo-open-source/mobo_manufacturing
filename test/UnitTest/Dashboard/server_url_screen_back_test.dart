import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/SwitchAccount/server_url_screen.dart';
import 'package:mobo_manufacturing_app/LoginPage/models/session_model.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/network_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Back out of "Add Account" lands on Configuration — the screen that opened
/// it. Both the arrow and the system back used to push a brand-new Dashboard on
/// top of the stack, which is not Configuration and leaves a stray route behind.
class _IdleNetwork extends NetworkService {
  @override
  Future<List<String>> fetchDatabaseList(String url) async => [];
}

class _Navigation extends NavigatorObserver {
  final List<Route<dynamic>> pushed = [];
  final List<Route<dynamic>> popped = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pushed.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      popped.add(route);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late GlobalKey<NavigatorState> navigator;
  late _Navigation observer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    navigator = GlobalKey<NavigatorState>();
    observer = _Navigation();
  });

  /// Configuration (a stand-in page) with Add Account opened over it, the way
  /// the Add Account button does it.
  Future<void> openAddAccount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [observer],
        home: const Scaffold(body: Text('configuration')),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute(
        builder: (_) => ServerUrlScreen(
          serverUrl: '',
          database: '',
          session: SessionModel(sessionId: 'session'),
          networkService: _IdleNetwork(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add Account'), findsOneWidget);
  }

  testWidgets('the back arrow returns to Configuration', (tester) async {
    await openAddAccount(tester);
    final pushedBefore = observer.pushed.length;

    await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
    await tester.pumpAndSettle();

    expect(find.text('configuration'), findsOneWidget);
    expect(find.text('Add Account'), findsNothing);
    // Nothing was pushed — in particular no second Dashboard.
    expect(observer.pushed.length, pushedBefore);
    expect(navigator.currentState!.canPop(), isFalse);
  });

  testWidgets('the system back gesture returns to Configuration', (
    tester,
  ) async {
    await openAddAccount(tester);
    final pushedBefore = observer.pushed.length;

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('configuration'), findsOneWidget);
    expect(find.text('Add Account'), findsNothing);
    expect(observer.pushed.length, pushedBefore);
  });

  testWidgets('back leaves exactly one route, not a growing stack', (
    tester,
  ) async {
    await openAddAccount(tester);
    final popsBefore = observer.popped.length;

    await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
    await tester.pumpAndSettle();

    expect(observer.popped.length - popsBefore, 1);
  });
}
