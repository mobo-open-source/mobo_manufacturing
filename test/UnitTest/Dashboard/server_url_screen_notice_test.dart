import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/SwitchAccount/server_url_screen.dart';
import 'package:mobo_manufacturing_app/LoginPage/models/session_model.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/network_service.dart';
import 'package:mobo_manufacturing_app/shared/utils/database_expiry.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeNetwork extends NetworkService {
  @override
  Future<List<String>> fetchDatabaseList(String url) async => ['prod'];
}

/// Add Account: when the credentials screen gives up because the database has
/// expired it pops back here with the reason, which is shown under the form
/// until the user changes the server address, protocol or database.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const message = DatabaseExpiredException.message;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> reachCredentialsScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        // The default InkSparkle splash needs a shader the test engine
        // cannot load.
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: ServerUrlScreen(
          serverUrl: '',
          database: '',
          session: SessionModel(sessionId: 'session'),
          networkService: _FakeNetwork(),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(
      find.byType(TextFormField).first,
      'odoo.example.com',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    await tester.tap(find.byType(ElevatedButton));
    await tester.pumpAndSettle();
  }

  NavigatorState navigator(WidgetTester tester) =>
      tester.state<NavigatorState>(find.byType(Navigator));

  Future<void> returnWith(WidgetTester tester, String? result) async {
    navigator(tester).pop(result);
    await tester.pumpAndSettle();
  }

  testWidgets('shows the reason handed back by the credentials screen', (
    tester,
  ) async {
    await reachCredentialsScreen(tester);
    expect(find.byType(ServerUrlScreen), findsNothing);

    await returnWith(tester, message);

    expect(find.byType(ServerUrlScreen), findsOneWidget);
    expect(find.text(message), findsOneWidget);
  });

  testWidgets('a plain Back shows no reason', (tester) async {
    await reachCredentialsScreen(tester);

    await returnWith(tester, null);

    expect(find.text(message), findsNothing);
  });

  testWidgets('drops the reason once the server address is edited', (
    tester,
  ) async {
    await reachCredentialsScreen(tester);
    await returnWith(tester, message);

    await tester.enterText(
      find.byType(TextFormField).first,
      'other.example.com',
    );
    await tester.pump();

    expect(find.text(message), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });
}
