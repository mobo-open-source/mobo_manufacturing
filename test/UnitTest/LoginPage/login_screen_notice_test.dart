import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/LoginPage/pages/login_page.dart';
import 'package:mobo_manufacturing_app/core/providers/motion_provider.dart';
import 'package:mobo_manufacturing_app/shared/utils/database_expiry.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the user lands after an expired database ends their session: the
/// server screen, with the reason under the form.
///
/// The reason is kept apart from the screen's own error — loading the
/// database list resets that on every address change — and goes only when the
/// user changes the address or the protocol.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const message = DatabaseExpiredException.message;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// The test font is far wider than the app's, which overflows the 72px
  /// protocol dropdown whatever this change does, so text is scaled down.
  Widget app({String? initialError}) => ChangeNotifierProvider(
    create: (_) => MotionProvider(),
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(0.4)),
        child: child!,
      ),
      home: LoginScreen(initialError: initialError),
    ),
  );

  Future<void> pumpLogin(WidgetTester tester, {String? initialError}) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app(initialError: initialError));
    await tester.pump();
  }

  /// Taken off screen before the address debounce (1s) can reach the network.
  /// The screen also leaves a 2s delay running that nothing cancels, so it is
  /// let to run out.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  Finder urlField() => find.byType(TextFormField).first;

  testWidgets('shows the reason on arrival', (tester) async {
    await pumpLogin(tester, initialError: message);

    expect(find.text(message), findsOneWidget);
  });

  testWidgets('shows nothing extra without a reason', (tester) async {
    await pumpLogin(tester);

    expect(find.text(message), findsNothing);
  });

  testWidgets('keeps the reason while the field is only focused', (
    tester,
  ) async {
    await pumpLogin(tester, initialError: message);

    await tester.tap(urlField());
    await tester.pump();

    expect(find.text(message), findsOneWidget);
    await leave(tester);
  });

  testWidgets('drops the reason once the server address is edited', (
    tester,
  ) async {
    await pumpLogin(tester, initialError: message);

    await tester.enterText(urlField(), 'odoo.example.com');
    await tester.pump();
    // The message line fades out over 320ms.
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(message), findsNothing);
    await leave(tester);
  });

  testWidgets('drops the reason when the protocol is changed', (tester) async {
    await pumpLogin(tester, initialError: message);

    tester
        .widget<DropdownButton2<String>>(
          find.byType(DropdownButton2<String>).first,
        )
        .onChanged!('http://');
    await tester.pump();
    // The message line fades out over 320ms.
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(message), findsNothing);
    await leave(tester);
  });

  testWidgets('the reason fits a narrow phone without overflowing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(280, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app(initialError: message));
    await tester.pump();

    expect(find.text(message), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
