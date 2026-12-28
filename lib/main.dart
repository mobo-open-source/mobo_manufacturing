import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'Dashboard/services/app_bootstrapper.dart';
import 'Dashboard/services/settings_storage_service.dart';
import 'LoginPage/pages/login_page.dart';
import 'MO/pages/MoForm/service/background_timer_service.dart';
import 'core/company/providers/company_provider.dart';
import 'core/company/session/company_session_manager.dart';
import 'core/network/device_user_agent.dart';
import 'core/security/server_trust.dart';
import 'core/security/untrusted_certificate_dialog.dart';
import 'core/providers/motion_provider.dart';
import 'core/providers/theme_provider.dart';
import 'screens/get_started/get_started_screen.dart';
import 'screens/splash/video_splash_screen.dart';
import 'package:provider/provider.dart';
import 'MO/pages/MoForm/service/mo_form_service.dart';
import 'MO/pages/MoList/service/hive/models.dart';
import 'core/navigation/global_keys.dart';
import 'core/session/account_switcher.dart';
import 'core/navigation/unfocus.dart';

/// Entry point of the Mobo Manufacturing app.
///
/// Initializes:
/// - Flutter bindings
/// - Timezone database
/// - Background timer service
/// - Hive (with adapters & boxes for offline caching)
/// - Settings storage
/// - All global providers (motion, theme, company, services)
///
/// Then runs the app wrapped in MultiProvider with reduced motion support.
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  // Before the first request, so Odoo's Devices list names this phone.
  await DeviceUserAgent.init();
  // Also before it: a certificate the device does not trust is refused unless
  // the user approves it.
  ServerTrust.onUntrusted = askToTrustCertificate;
  await ServerTrust.install();

  // Start background timer service (periodic sync, etc.)
  final timerService = BackgroundTimerService();
  timerService.initialize();

  // Initialize Hive for local caching (products, BOMs, users, work centers)
  await Hive.initFlutter();

  // Register Hive adapters (only once)
  if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(HiveProductAdapter());
  if (!Hive.isAdapterRegistered(1)) {
    Hive.registerAdapter(HiveWorkCenterAdapter());
  }
  if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(HiveBomAdapter());
  if (!Hive.isAdapterRegistered(3)) {
    Hive.registerAdapter(HiveUserModelAdapter());
  }

  // Open required Hive boxes
  if (!Hive.isBoxOpen('products')) await Hive.openBox<HiveProduct>('products');
  if (!Hive.isBoxOpen('bom')) await Hive.openBox<HiveBom>('bom');
  if (!Hive.isBoxOpen('users')) await Hive.openBox<HiveUserModel>('users');
  if (!Hive.isBoxOpen('workCenters')) {
    await Hive.openBox<HiveWorkCenter>('workCenters');
  }

  // Load app settings (e.g. reduce motion preference)
  final settingsStorageService = SettingsStorageService();
  await settingsStorageService.initialize();
  final reduceMotion = settingsStorageService.getBool('reduceMotion') ?? false;

  runApp(
    MultiProvider(
      providers: [
        // Motion/accessibility settings, seeded with the stored preference
        ChangeNotifierProvider(
          create: (_) => MotionProvider()..setReduceMotion(reduceMotion),
        ),

        // Theme switching (light/dark)
        ChangeNotifierProvider(create: (_) => ThemeProvider()),

        // Company/session context
        ChangeNotifierProvider(
          create: (_) {
            final p = CompanyProvider();
            p.initialize();
            return p;
          },
        ),

        // Global settings service access
        Provider<SettingsStorageService>.value(value: settingsStorageService),

        // MO form service
        Provider<MoFormService>(create: (_) => MoFormService()),
      ],
      child: AppBootstrapper.provideAll(child: const LoginApp()),
    ),
  );
}

/// Root widget of the application.
///
/// Configures:
/// - MaterialApp with light/dark themes from ThemeProvider
/// - Global navigation & scaffold keys
/// - Fade transitions with reduced motion support
/// - Named routes + onGenerateRoute for dynamic page transitions
class LoginApp extends StatefulWidget {
  const LoginApp({super.key});

  @override
  State<LoginApp> createState() => _LoginAppState();
}

class _LoginAppState extends State<LoginApp> with WidgetsBindingObserver {
  bool isDarkMode = false;
  bool _wasBackgrounded = false;

  @override
  void initState() {
    super.initState();
    CompanySessionManager.onSessionEnded = _onSessionEnded;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CompanySessionManager.onSessionEnded = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _wasBackgrounded = true;
    if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      // The session may have been ended in Odoo while the app was away
      // (Preferences → Devices → Log out); land on login now rather than at
      // the next refresh.
      unawaited(CompanySessionManager.verifySession());
    }
  }

  /// The server ended the session (Odoo's Preferences → Devices → Log out, a
  /// password change, `db_name` moving to another database): sign out of
  /// that account and open login with the reason.
  ///
  /// The same steps as the logout dialog, except the server-side end (the
  /// server already did it) and the other saved accounts, which stay.
  Future<void> _onSessionEnded() async {
    final context = navigatorKey.currentContext;
    if (context != null && context.mounted) {
      AppBootstrapper.resetAppState(context);
    }
    final service = FlutterBackgroundService();
    if (await service.isRunning()) service.invoke('stopService');
    await AccountSwitcher.signOut(
      keepOtherAccounts: true,
      endServerSession: false,
    );
    navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) =>
            const LoginScreen(initialError: SessionEndedException.userMessage),
      ),
      (_) => false,
    );
  }

  void toggleTheme(bool value) {
    setState(() {
      isDarkMode = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);

    return MaterialApp(
      title: 'mobo Manufacturing',
      // Use dynamic theme from provider
      theme: themeProvider.lightTheme,
      darkTheme: themeProvider.darkTheme,
      themeMode: themeProvider.themeMode,
      debugShowCheckedModeBanner: false,
      // Global keys for scaffold messenger & navigation
      scaffoldMessengerKey: scaffoldMessengerKey,
      navigatorKey: navigatorKey,
      navigatorObservers: [routeObserver, UnfocusNavigatorObserver()],
      // Tapping outside a focused field does nothing in Flutter by default, so
      // a dropdown's open text field and the keyboard would just sit there.
      // One app-wide handler (and the observer above, for routes) instead of
      // one per screen or field — see core/navigation/unfocus.dart.
      builder: unfocusOnOutsideTap,
      initialRoute: '/',
      routes: {
        '/': (context) => VideoSplashScreen(),
        '/get_started': (context) => GetStartedScreen(),
        '/login': (context) => LoginScreen(),
      },
      // Custom route generator with reduced motion support
      onGenerateRoute: (settings) {
        final motionProvider = Provider.of<MotionProvider>(
          navigatorKey.currentContext!,
          listen: false,
        );

        WidgetBuilder builder;
        switch (settings.name) {
          case '/get_started':
            builder = (_) => const GetStartedScreen();
            break;
          case '/login':
            builder = (_) => const LoginScreen();
            break;
          case '/':
          default:
            builder = (_) => const VideoSplashScreen();
        }

        return PageRouteBuilder(
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionDuration: motionProvider.reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 300),
          reverseTransitionDuration: motionProvider.reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (motionProvider.reduceMotion) return child;
            return FadeTransition(opacity: animation, child: child);
          },
        );
      },
    );
  }
}
