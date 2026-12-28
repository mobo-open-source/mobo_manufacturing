import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive_ce/hive.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../Dashboard/pages/dashboard_mo.dart';
import '../../MO/pages/MoList/service/hive/models.dart';
import '../../core/company/session/company_session_manager.dart';
import '../../core/providers/motion_provider.dart';
import '../../core/security/secure_storage_service.dart';
import '../../core/session/account_switcher.dart';
import '../../globals.dart';
import '../../shared/utils/database_expiry.dart';
import '../models/auth_model.dart';
import '../pages/get_started_screen.dart';
import '../pages/login_page.dart';
import '../services/app_install_check.dart';
import '../services/auth_service.dart';
import '../services/odoo_server_database.dart';
import '../services/storage_service.dart';
import '../../shared/widgets/access_denied_dialog.dart';
import '../../shared/widgets/dialog_heading.dart';
import '../../shared/widgets/snackbar.dart';

/// Controls authentication flow and navigation decisions.
///
/// Responsible for:
/// • Checking stored login status
/// • Handling biometric authentication (if enabled)
/// • Navigating users to the correct screen (Dashboard / Login / Get Started)
///
/// Works as a bridge between UI navigation and authentication services.
class AuthController {
  final AuthService _authService;
  final StorageService _storageService;

  /// Creates an [AuthController].
  ///
  /// Requires:
  /// • [AuthService] for biometric authentication
  /// • [StorageService] for login persistence
  AuthController({
    required AuthService authService,
    required StorageService storageService,
  }) : _authService = authService,
       _storageService = storageService;

  /// Checks whether the user is logged in and if local authentication is enabled.
  ///
  /// Returns an [AuthModel] containing:
  /// • Login status
  /// • Local authentication preference
  Future<AuthModel> checkLoginStatus() async {
    final status = await _storageService.getLoginStatus();
    return AuthModel(
      isLoggedIn: status['isLoggedIn'],
      useLocalAuth: status['useLocalAuth'],
    );
  }

  /// Handles the complete authentication flow and navigates accordingly.
  ///
  /// Flow:
  /// • If user is logged in and App Lock is on → ask for biometrics first
  /// • If that fails → close the app
  /// • Otherwise validate the session → Navigate to Dashboard
  /// • If user not logged in → Navigate to Login
  Future<void> handleAuthentication(
    BuildContext context,
    AuthModel authModel,
  ) async {
    if (authModel.isLoggedIn) {
      // App Lock comes first: nothing about the account is checked, loaded or
      // shown until the biometrics pass.
      if (authModel.useLocalAuth && !await _passAppLock(context)) return;

      // Before the module and access checks: an expired database is refused
      // first, and the saved session is not worth reopening.
      if (await _isDatabaseExpired()) {
        if (context.mounted) await _forceLogoutDueToDatabaseExpired(context);
        return;
      }

      final isInstalled = await AppInstallCheck().checkRequiredModules();
      if (!context.mounted) return;
      if (!isInstalled) {
        await _forceLogoutDueToModuleMissing(context);
        return;
      }

      final accessStatus = await AppInstallCheck().checkManufacturingAccess();
      if (!context.mounted) return;
      if (accessStatus != ManufacturingAccessStatus.granted) {
        await _forceLogoutDueToAccessDenied(
          context,
          isPortalUser: accessStatus == ManufacturingAccessStatus.portalUser,
        );
        return;
      }

      await _navigateToDashboard(context);
    } else {
      await _navigateToLogin(context);
    }
  }

  /// Whether the database behind the saved session has expired.
  ///
  /// Fails open: no session, offline, a timeout or any error counts as "not
  /// expired", so only a definite answer from the server blocks anyone.
  Future<bool> _isDatabaseExpired() async {
    try {
      return await DatabaseExpiry.isExpired(
        await CompanySessionManager.getClientEnsured(),
      );
    } catch (_) {
      return false;
    }
  }

  /// Signs the current account out and routes to the login screen with the
  /// expiry message under the form.
  ///
  /// Only the active account is ended — the other saved accounts, and their
  /// saved passwords, stay — unlike [_clearSessionAndNavigateToLogin], which
  /// forgets every account.
  Future<void> _forceLogoutDueToDatabaseExpired(BuildContext context) async {
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);
    await _stopBackgroundService();
    await AccountSwitcher.signOut(keepOtherAccounts: true);

    if (!context.mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) =>
            const LoginScreen(initialError: DatabaseExpiredException.message),
        transitionDuration: motionProvider.reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 300),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          if (motionProvider.reduceMotion) return child;
          return FadeTransition(opacity: animation, child: child);
        },
      ),
      (route) => false,
    );
  }

  /// Asks for the device biometrics — or the device password — when App Lock
  /// is on.
  ///
  /// Returns true when the app may continue. A phone whose PIN, pattern and
  /// fingerprint were removed after the lock was turned on has nothing to ask
  /// for: the lock has been switched off and the app opens, instead of closing
  /// on every launch. On anything else the user is told why and the app
  /// closes — there is no way past the lock short of passing it.
  Future<bool> _passAppLock(BuildContext context) async {
    final result = await _authService.authenticateWithBiometrics();
    if (result == AuthenticationResult.success ||
        result == AuthenticationResult.unavailable) {
      return true;
    }

    if (context.mounted) {
      CustomSnackbar.showError(context, switch (result) {
        AuthenticationResult.failure =>
          'Authentication failed. App will close.',
        _ => 'Something went wrong with authentication. App will close.',
      });
    }
    if (Platform.isAndroid) {
      SystemNavigator.pop();
    } else if (Platform.isIOS) {
      exit(0);
    }
    return false;
  }

  /// Navigates user to the Dashboard screen.
  Future<void> _navigateToDashboard(BuildContext context) async {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const DashboardMoPage()),
    );
  }

  /// Clears session, storage, secure credentials, background sync, and
  /// offline Hive caches, then routes the user back to Login.
  ///
  /// Shared by both forced-logout paths below — used whenever an
  /// already-active session turns out to be invalid on resume (revoked
  /// access or a module no longer installed), since login status is
  /// normally restored from local storage without re-checking the server.
  ///
  /// App Lock goes with the session, as it does on Logout: `prefs.clear()`
  /// turns it off and it is not put back.
  Future<void> _clearSessionAndNavigateToLogin(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final urlHistory = prefs.getStringList('urlHistory') ?? [];
    final isGetStarted = prefs.getBool('hasSeenGetStarted') ?? false;

    await OdooServerDatabase.clearPreferencesKeepingDatabases(prefs);
    await prefs.setStringList('urlHistory', urlHistory);
    await prefs.setBool('hasSeenGetStarted', isGetStarted);

    await _storageService.clearAccounts();
    await CompanySessionManager.clearSessionCache();
    await SecureStorageService().deleteAllPasswords();
    await _stopBackgroundService();

    final productBox = Hive.isBoxOpen('products')
        ? Hive.box<HiveProduct>('products')
        : await Hive.openBox<HiveProduct>('products');
    final bomBox = Hive.isBoxOpen('bom')
        ? Hive.box<HiveBom>('bom')
        : await Hive.openBox<HiveBom>('bom');
    final userBox = Hive.isBoxOpen('users')
        ? Hive.box<HiveUserModel>('users')
        : await Hive.openBox<HiveUserModel>('users');
    final workCenterBox = Hive.isBoxOpen('workCenters')
        ? Hive.box<HiveWorkCenter>('workCenters')
        : await Hive.openBox<HiveWorkCenter>('workCenters');

    await productBox.clear();
    await bomBox.clear();
    await userBox.clear();
    await workCenterBox.clear();

    if (!context.mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, '/login', (route) => false);
  }

  /// Logs out a previously-authenticated session whose manufacturing access
  /// has since been revoked — or which turned out to be a portal account —
  /// then routes the user back to Login and shows the Access Denied dialog.
  Future<void> _forceLogoutDueToAccessDenied(
    BuildContext context, {
    bool isPortalUser = false,
  }) async {
    await _clearSessionAndNavigateToLogin(context);

    if (context.mounted) {
      await showAccessDeniedDialog(context, isPortalUser: isPortalUser);
    }
  }

  /// Logs out a previously-authenticated session whose required Manufacturing
  /// module has since been uninstalled on the server, then routes the user
  /// back to Login and shows the Module Missing dialog.
  Future<void> _forceLogoutDueToModuleMissing(BuildContext context) async {
    await _clearSessionAndNavigateToLogin(context);

    if (context.mounted) {
      _showModuleMissingDialog(context);
    }
  }

  /// Displays a blocking dialog informing the user that the required
  /// Manufacturing module is not installed on the server.
  void _showModuleMissingDialog(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titlePadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
        title: DialogHeading(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
          child: Row(
            children: [
              const HugeIcon(
                icon: HugeIcons.strokeRoundedAlertCircle,
                color: AppStyle.primaryColor,
                size: 24,
              ),
              const SizedBox(width: 12),
              Text(
                'Module Missing',
                style: GoogleFonts.manrope(
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                  color: Colors.black,
                ),
              ),
            ],
          ),
        ),
        content: Text(
          'The required "Manufacturing" module is not installed. Please contact your administrator to enable it.',
          style: GoogleFonts.manrope(
            fontSize: 15,
            color: Colors.black87,
            height: 1.5,
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppStyle.primaryColor,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
                elevation: 0,
              ),
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: Text(
                'Back to Login',
                style: GoogleFonts.manrope(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Stops the running background sync service, if active.
  Future<void> _stopBackgroundService() async {
    final service = FlutterBackgroundService();
    final isRunning = await service.isRunning();
    if (isRunning) {
      service.invoke('stopService');
      await Future.delayed(const Duration(seconds: 1));
    }
  }

  /// Navigates user to Login or Get Started screen based on app onboarding state.
  ///
  /// Uses:
  /// • MotionProvider → For reduced motion accessibility
  /// • SharedPreferences → To check onboarding completion
  Future<void> _navigateToLogin(BuildContext context) async {
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);
    final prefs = await SharedPreferences.getInstance();
    bool isGetStarted = prefs.getBool('hasSeenGetStarted') ?? false;
    if (!context.mounted) return;
    if (isGetStarted) {
      Navigator.pushReplacement(
        context,
        PageRouteBuilder(
          pageBuilder: (context, animation, secondaryAnimation) =>
              const LoginScreen(),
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
        ),
      );
    } else {
      Navigator.pushReplacement(
        context,
        PageRouteBuilder(
          pageBuilder: (context, animation, secondaryAnimation) =>
              const GetStartedScreen(),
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
        ),
      );
    }
  }
}
