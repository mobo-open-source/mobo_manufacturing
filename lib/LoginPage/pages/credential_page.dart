import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobo_manufacturing_app/LoginPage/pages/reset_password.dart';
import 'package:mobo_manufacturing_app/LoginPage/pages/totp_page.dart';
import 'package:mobo_manufacturing_app/core/company/services/session_service.dart';
import '../../Dashboard/services/app_bootstrapper.dart';
import '../../MO/pages/MoList/service/hive/models.dart';
import '../../core/company/session/company_session_manager.dart';
import '../../core/providers/motion_provider.dart';
import '../../core/security/secure_storage_service.dart';
import '../../globals.dart';
import '../../shared/utils/database_expiry.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../Dashboard/pages/dashboard_mo.dart';
import '../../shared/widgets/access_denied_dialog.dart';
import '../bloc/login/login_bloc.dart';
import '../bloc/login/login_event.dart';
import '../bloc/login/login_state.dart';
import '../services/app_install_check.dart';
import '../services/auth_service.dart';
import '../services/network_service.dart';
import '../services/odoo_server_database.dart';
import '../services/storage_service.dart';
import '../../shared/widgets/dialog_heading.dart';
import '../widgets/login_layout.dart';

/// Screen for entering user login credentials.
///
/// This page handles:
/// • Username and password input
/// • Login submission using [LoginBloc]
/// • TOTP navigation when two-factor authentication is required
/// • Manufacturing module validation after login
/// • Session cleanup if required module is missing
/// • URL history storage for quick login reuse
///
/// Integrates with:
/// • [LoginBloc] → Authentication state management
/// • [SessionService] → Session handling
/// • [StorageService] → Local login/session persistence
/// • [MotionProvider] → Reduced motion accessibility
class CredentialsPage extends StatefulWidget {
  final String protocol;
  final String url;
  final String database;

  /// Whether the server hides its database list (`list_db = False`) but picks
  /// its own database; [database] is then empty and the name is learned at
  /// sign-in.
  final bool serverPicksDatabase;

  /// Creates a [CredentialsPage].
  ///
  /// Requires server connection details.
  const CredentialsPage({
    super.key,
    required this.protocol,
    required this.url,
    required this.database,
    this.serverPicksDatabase = false,
  });

  @override
  State<CredentialsPage> createState() => _CredentialsPageState();
}

/// State for [CredentialsPage].
///
/// Manages:
/// • Form validation
/// • Loading state
/// • Login submission flow
/// • URL history persistence
/// • Background service control
class _CredentialsPageState extends State<CredentialsPage> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _isLoading = false;
  bool _isPasswordVisible = false;

  /// Whether the two-factor challenge is currently on screen.
  bool _totpRouteOpen = false;

  /// Displays dialog when required Manufacturing module is missing.
  ///
  /// Prevents user from entering dashboard if module
  /// dependency is not installed on server.
  void showModuleMissingDialog(BuildContext context) {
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

  /// Saves login server history including protocol and username.
  ///
  /// Maintains last 10 login entries.
  /// Removes duplicate entries automatically.
  Future<void> _saveUrlHistoryWithProtocol(
    String protocol,
    String url,
    String database,
    String username,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    List<String> history = prefs.getStringList('urlHistory') ?? [];

    String finalProtocol = protocol;
    String finalUrl = url.trim();

    if (finalUrl.startsWith('https://')) {
      finalProtocol = 'https://';
      finalUrl = finalUrl.replaceFirst('https://', '');
    } else if (finalUrl.startsWith('http://')) {
      finalProtocol = 'http://';
      finalUrl = finalUrl.replaceFirst('http://', '');
    }

    final entry = jsonEncode({
      'protocol': finalProtocol,
      'url': finalUrl,
      'db': database,
      'username': username,
    });

    history.removeWhere((e) {
      final d = jsonDecode(e);
      return d['url'] == finalUrl && d['protocol'] == finalProtocol;
    });

    history.insert(0, entry);
    await prefs.setStringList('urlHistory', history.take(10).toList());
  }

  /// Builds the credentials login UI and wires authentication state handling.
  ///
  /// Responsibilities:
  /// • Applies theme-based background styling (dark/light mode)
  /// • Initializes [LoginBloc] with required services
  /// • Handles navigation based on login states:
  ///   - Navigates to TOTP screen when 2FA is required
  ///   - Navigates to Dashboard on successful login
  ///   - Shows error messages when login fails
  ///
  /// UI Features:
  /// • Manufacturing branded background layout
  /// • Username and password input fields
  /// • Password visibility toggle
  /// • Forgot password navigation
  /// • Animated transitions respecting reduced motion accessibility
  ///
  /// Post Login Validation:
  /// • Verifies required Manufacturing module installation
  /// • Clears session, storage, Hive cache, and background services if missing
  /// • Preserves URL history and onboarding state during forced cleanup
  ///
  /// State Handling:
  /// • Uses [BlocConsumer] to separate UI rendering and side effects
  /// • Shows loading indicator while login request is processing
  ///
  /// Returns:
  /// • Fully configured credentials login screen widget tree
  @override
  Widget build(BuildContext context) {
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);

    return BlocProvider(
      create: (_) => LoginBloc(
        NetworkService(),
        AuthService(),
        StorageService(),
        SessionService(),
      ),
      child: PopScope(
        canPop: !_isLoading,
        child: LoginLayout(
          title: 'Sign In',
          subtitle: 'Enter your credentials to access the app',
          backButton: LoginBackButton(
            onPressed: _isLoading ? null : () => Navigator.of(context).pop(),
          ),
          child: BlocConsumer<LoginBloc, LoginState>(
            listener: (context, state) async {
              if (state.databaseExpired) {
                setState(() => _isLoading = false);
                // Nothing on this form can fix an expired database,
                // so go back to the server screen, which shows why.
                Navigator.of(context).pop(DatabaseExpiredException.message);
                return;
              }
              if (state.moduleMissing) {
                setState(() => _isLoading = false);
                showModuleMissingDialog(context);
                return;
              }
              if (state.accessDenied) {
                setState(() => _isLoading = false);
                showAccessDeniedDialog(
                  context,
                  isPortalUser: state.isPortalUser,
                );
                return;
              }
              if (state is LoginTotpRequired) {
                // Guarded: a second state change while the challenge
                // is open would stack another copy of it on top.
                if (_totpRouteOpen) return;
                _totpRouteOpen = true;
                final bloc = context.read<LoginBloc>();
                final rejection = await Navigator.push<TotpRejection>(
                  context,
                  MaterialPageRoute<TotpRejection>(
                    builder: (_) => TotpPage(
                      serverUrl: state.url,
                      database: state.database,
                      username: state.username,
                      password: state.password,
                      protocol: state.protocol,
                    ),
                  ),
                );
                // Back from the challenge without answering it. The
                // overlay was left up by the submit that opened it,
                // and the pending 2FA state has to go too or this
                // screen reopens the page the user just left.
                _totpRouteOpen = false;
                if (!mounted) return;
                setState(() => _isLoading = false);
                bloc.add(ResetLogin());
                // The code screen found the database expired: same
                // way out as a password sign-in.
                if (rejection == TotpRejection.databaseExpired &&
                    context.mounted) {
                  Navigator.of(context).pop(DatabaseExpiredException.message);
                }
                return;
              }
              if (state is LoginSuccess) {
                // Stays "Signing" (button disabled) until this
                // screen is left: the module check and the app
                // reload below take a while, and a second tap in
                // between would start another sign-in.
                try {
                  final checker = AppInstallCheck();
                  final isInstalled = await checker.checkRequiredModules();

                  if (!isInstalled) {
                    final prefs = await SharedPreferences.getInstance();
                    List<String> urlHistory =
                        prefs.getStringList('urlHistory') ?? [];
                    bool isGetStarted =
                        prefs.getBool('hasSeenGetStarted') ?? false;

                    await OdooServerDatabase.clearPreferencesKeepingDatabases(
                      prefs,
                    );

                    await prefs.setStringList('urlHistory', urlHistory);
                    await prefs.setBool('hasSeenGetStarted', isGetStarted);
                    await StorageService().clearAccounts();
                    await CompanySessionManager.clearSessionCache();
                    await SecureStorageService().deleteAllPasswords();
                    await stopBackgroundService();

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
                    Navigator.pushNamedAndRemoveUntil(
                      context,
                      '/login',
                      (route) => false,
                    );
                    if (context.mounted) {
                      showModuleMissingDialog(context);
                    }
                    return;
                  } else {
                    // Awaited so the dashboard opens with the company
                    // selector already filled instead of showing
                    // "No companies".
                    if (!context.mounted) return;
                    await AppBootstrapper.reloadAppBlocs(context);
                    if (!context.mounted) return;
                    Navigator.of(context).pushReplacement(
                      PageRouteBuilder(
                        pageBuilder: (context, animation, secondaryAnimation) =>
                            const DashboardMoPage(),
                        transitionDuration: motionProvider.reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 300),
                        reverseTransitionDuration: motionProvider.reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 300),
                        transitionsBuilder:
                            (context, animation, secondaryAnimation, child) {
                              if (motionProvider.reduceMotion) {
                                return child;
                              }
                              return FadeTransition(
                                opacity: animation,
                                child: child,
                              );
                            },
                      ),
                    );
                  }
                } finally {
                  if (mounted) setState(() => _isLoading = false);
                }
              }
              if (state.error != null && state.error!.isNotEmpty) {
                setState(() => _isLoading = false);
              }
            },
            builder: (context, state) => Form(
              key: _formKey,
              child: _buildLoginForm(context, state, motionProvider),
            ),
          ),
        ),
      ),
    );
  }

  /// The username and password fields, Forgot Password, the message line and
  /// Sign In — as in mobo CRM.
  Widget _buildLoginForm(
    BuildContext context,
    LoginState state,
    MotionProvider motionProvider,
  ) {
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LoginTextField(
            controller: _usernameController,
            hint: 'Username',
            prefixIcon: HugeIcons.strokeRoundedUser,
            enabled: !_isLoading,
            autofillHints: const [AutofillHints.username, AutofillHints.email],
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Username is required';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          LoginTextField(
            controller: _passwordController,
            hint: 'Password',
            prefixIcon: HugeIcons.strokeRoundedLockPassword,
            obscureText: !_isPasswordVisible,
            autofillHints: const [AutofillHints.password],
            enabled: !_isLoading,
            suffixIcon: IconButton(
              tooltip: _isPasswordVisible ? 'Hide password' : 'Show password',
              icon: Icon(
                _isPasswordVisible ? Icons.visibility : Icons.visibility_off,
                size: 20,
                color: Colors.black54,
              ),
              onPressed: () {
                setState(() => _isPasswordVisible = !_isPasswordVisible);
              },
            ),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Password is required';
              }
              return null;
            },
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _isLoading
                  ? null
                  : () => _openResetPassword(context, motionProvider),
              child: Text(
                'Forgot Password?',
                style: GoogleFonts.manrope(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: _isLoading ? Colors.white54 : Colors.white70,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          LoginErrorDisplay(error: state.error),
          LoginButton(
            text: 'Sign In',
            isLoading: _isLoading,
            onPressed: () => _submit(context),
            loadingWidget: LoadingAnimationWidget.staggeredDotsWave(
              color: Colors.white,
              size: 20,
            ),
          ),
        ],
      ),
    );
  }

  /// Opens the reset password screen for this server and database.
  void _openResetPassword(BuildContext context, MotionProvider motionProvider) {
    final duration = motionProvider.reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 300);
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) =>
            ResetPasswordScreen(
              url: widget.protocol + widget.url,
              database: widget.database,
            ),
        transitionDuration: duration,
        reverseTransitionDuration: duration,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          if (motionProvider.reduceMotion) return child;
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  /// Validates the form, saves the server to the history and signs in.
  ///
  /// No second sign-in starts while one is running: a tap that lands before
  /// the button has rebuilt as disabled is ignored too.
  Future<void> _submit(BuildContext context) async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    if (!_formKey.currentState!.validate()) {
      setState(() => _isLoading = false);
      return;
    }
    final url = widget.url.trim().replaceFirst(RegExp(r'^https?://'), '');
    final username = _usernameController.text.trim();
    await _saveUrlHistoryWithProtocol(
      widget.protocol,
      url,
      widget.database,
      username,
    );
    if (!context.mounted) return;
    context.read<LoginBloc>().add(
      LoginSubmitted(
        url: widget.protocol + url,
        database: widget.database,
        username: username,
        password: _passwordController.text.trim(),
        protocol: widget.protocol,
        serverPicksDatabase: widget.serverPicksDatabase,
      ),
    );
  }

  /// Stops running background service if active.
  ///
  /// Used during logout or invalid module state cleanup.
  Future<void> stopBackgroundService() async {
    final service = FlutterBackgroundService();
    final isRunning = await service.isRunning();

    if (isRunning) {
      service.invoke('stopService');
      await Future.delayed(const Duration(seconds: 1));
    } else {}
  }
}
