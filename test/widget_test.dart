import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/LoginPage/pages/login_page.dart';
import 'package:mobo_manufacturing_app/core/providers/motion_provider.dart';
import 'package:mobo_manufacturing_app/core/providers/theme_provider.dart';
import 'package:mobo_manufacturing_app/main.dart';
import 'package:mobo_manufacturing_app/screens/get_started/get_started_screen.dart';
import 'package:mobo_manufacturing_app/screens/splash/video_splash_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Smoke test of the app root: [LoginApp] with the providers it reads, as
/// `main()` builds it, on a first run (nothing stored).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('first run: splash, then Get Started, then the login screen', (
    tester,
  ) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => MotionProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: const LoginApp(),
      ),
    );
    expect(find.byType(VideoSplashScreen), findsOneWidget);

    // There is no video plugin under test, so the splash moves on at once
    // (as it does when its video fails), and the app-open count it records
    // after 2s is let through.
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(find.byType(VideoSplashScreen), findsNothing);
    expect(find.byType(GetStartedScreen), findsOneWidget);

    await tester.tap(find.text('Get Started'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GetStartedScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
    // Onboarding is not shown again on the next launch.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('hasSeenGetStarted'), isTrue);
  });
}
