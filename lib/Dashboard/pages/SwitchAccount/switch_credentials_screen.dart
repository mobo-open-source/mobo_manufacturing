import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../LoginPage/models/session_model.dart';
import '../../../LoginPage/pages/totp_page.dart';
import '../../../LoginPage/services/app_install_check.dart';
import '../../../LoginPage/services/odoo_server_database.dart';
import '../../../LoginPage/services/storage_service.dart';
import '../../../LoginPage/widgets/login_layout.dart';
import '../../../core/company/session/company_session_manager.dart';
import '../../../core/navigation/flow_navigation.dart';
import '../../../core/network/odoo_user_agent_client.dart';
import '../../../core/providers/motion_provider.dart';
import '../../../core/security/secure_storage_service.dart';
import '../../../core/session/previous_account.dart';
import '../../../shared/utils/database_expiry.dart';
import '../../../shared/widgets/access_denied_dialog.dart';
import '../../../shared/widgets/module_missing_dialog.dart';
import '../../services/app_bootstrapper.dart';
import '../dashboard_mo.dart';

/// Screen where the user enters username and password to authenticate with the Odoo server.
///
/// This screen is part of the account switching / multi-account flow.
/// It handles:
/// - Credential input with validation
/// - Login via CompanySessionManager
/// - Saving account details to persistent storage
/// - 2FA redirection (TOTP) when required
/// - Required module check (Manufacturing)
/// - Cleanup & redirect to login if critical modules are missing
/// - Background service management
/// - History persistence for quick re-login
class SwitchCredentialsScreen extends StatefulWidget {
  final String serverUrl;
  final String database;
  final String protocol;
  final String urlInput;
  final SessionModel session;

  /// Whether the server hides its database list (`list_db = False`) but picks
  /// its own database; [database] is then empty and the name is learned at
  /// sign-in.
  final bool serverPicksDatabase;

  const SwitchCredentialsScreen({
    super.key,
    required this.serverUrl,
    required this.database,
    required this.protocol,
    required this.urlInput,
    required this.session,
    this.serverPicksDatabase = false,
  });

  @override
  State<SwitchCredentialsScreen> createState() =>
      _SwitchCredentialsScreenState();
}

class _SwitchCredentialsScreenState extends State<SwitchCredentialsScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _isLoading = false;
  bool _isPasswordVisible = false;
  String? _errorMessage;

  /// The account that was signed in when this attempt started — what gets put
  /// back if the new account is refused. Captured when the credentials are
  /// submitted, because that is the last moment the stored session is still
  /// the previous account's.
  PreviousAccount? _previous;

  /// Abandons the Add Account flow and returns to the Configuration screen it
  /// was opened from (Configuration → server address → this screen).
  ///
  /// Neither a server without the Manufacturing module nor an account the app
  /// refuses can be completed from here, and leaving the user on this form
  /// only invites them to retry something that cannot succeed.
  void _returnToConfiguration() {
    if (!mounted) return;
    popFlowScreens(context, 2);
  }

  /// Saves the server + credentials to history (most recent first, max 10 entries)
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

    // Normalize URL format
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

    // Remove duplicate entry for this server
    history.removeWhere((e) {
      final d = jsonDecode(e);
      return d['url'] == finalUrl && d['protocol'] == finalProtocol;
    });

    history.insert(0, entry);
    await prefs.setStringList('urlHistory', history.take(10).toList());
  }

  /// Attempts to log in, save session/account, check modules, and navigate accordingly.
  Future<void> _addAccount() async {
    // A tap that lands before the button has rebuilt as disabled must not
    // start a second login.
    if (_isLoading) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // Normalize URL
      String finalUrl = widget.serverUrl.trim();
      String finalProtocol = widget.protocol;

      if (finalUrl.startsWith('https://')) {
        finalProtocol = 'https://';
        finalUrl = finalUrl.replaceFirst('https://', '');
      } else if (finalUrl.startsWith('http://')) {
        finalProtocol = 'http://';
        finalUrl = finalUrl.replaceFirst('http://', '');
      }
      final url = '$finalProtocol$finalUrl';

      // The account to put back if this one is refused. Taken now, because the
      // login below overwrites the stored session.
      _previous = await PreviousAccount.capture(fallback: widget.session);

      // Empty when the server picks its own database (its list is hidden):
      // its login page tells which one it is. That login-form session is kept
      // as the app's sign-in, so the account shows once in Odoo's Devices
      // list.
      final signedIn = widget.serverPicksDatabase && widget.database.isEmpty
          ? await withOdooUserAgentClient(
              (client) => OdooServerDatabase.signInOnServerDatabase(
                serverUrl: url,
                login: _usernameController.text.trim(),
                password: _passwordController.text.trim(),
                client: client,
              ),
            )
          : null;
      final database = signedIn?.database ?? widget.database;

      // Perform login
      final success = await CompanySessionManager.loginAndSaveSession(
        serverUrl: url,
        database: database,
        userLogin: _usernameController.text.trim(),
        password: _passwordController.text.trim(),
        existingSessionId: signedIn?.sessionId,
      );

      if (!success) throw Exception("Authentication failed.");

      final session = await CompanySessionManager.getCurrentSession();

      // Save account details
      final storageService = StorageService();
      await storageService.saveAccount({
        'userName': session?.userName,
        'userLogin': session?.userLogin,
        'userId': session?.userId,
        'sessionId': session?.sessionId,
        'serverVersion': session?.serverVersion,
        'userLang': session?.userLang,
        'partnerId': session?.partnerId,
        'userTimezone': session?.userTimezone,
        'companyId': session?.companyId,
        'companyName': session?.companyName,
        'isSystem': session?.isSystem,
        'version': session?.version,
        'allowedCompanyIds': session?.allowedCompanyIds,
        'url': url,
        'database': database,
        'image': '',
      });

      // Remember last username
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('lastUsername', _usernameController.text.trim());

      // Update history
      await _saveUrlHistoryWithProtocol(
        widget.protocol,
        finalUrl,
        database,
        _usernameController.text.trim(),
      );

      if (mounted) {
        // Check required modules
        final checker = AppInstallCheck();
        final isInstalled = await checker.checkRequiredModules();
        if (!mounted) return;

        final motionProvider = Provider.of<MotionProvider>(
          context,
          listen: false,
        );
        if (!isInstalled) {
          await prefs.remove('lastUsername');

          // Refused: forget the new account and sign the previous one back in,
          // so the Configuration screen the user returns to is still theirs.
          final previous = _previous;
          if (previous != null) {
            await previous.restore(addedUrl: url, addedDatabase: database);
          } else {
            await storageService.removeAccountByIdentity(
              url: url,
              database: database,
              userLogin: session?.userLogin ?? '',
            );
            await SecureStorageService().deletePassword(
              url: url,
              database: database,
              username: session?.userLogin ?? '',
            );
          }

          if (!mounted) return;
          await showModuleMissingDialog(
            context,
            actionLabel: 'Back to Configuration',
            onClose: _returnToConfiguration,
          );
          return;
        } else {
          // Success path: this login replaced the active session, so drop the
          // previous account's loaded state and company context before loading
          // the new one — the blocs and providers sit above the navigator and
          // survive the navigation below.
          AppBootstrapper.resetAppState(context);
          await AppBootstrapper.reloadAppBlocs(context);
          if (!mounted) return;

          Navigator.of(context).pushAndRemoveUntil(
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
                    if (motionProvider.reduceMotion) return child;
                    return FadeTransition(opacity: animation, child: child);
                  },
            ),
            (route) => false,
          );
        }
      }
    } catch (e) {
      // Matched on the type, ahead of every text check below: the message
      // contains "database", which the classifiers would read as a wrong one.
      // Authentication throws before the new session is persisted, so the
      // previous account is still active — there is nothing to roll back. Back
      // to the server screen, which shows why.
      if (e is DatabaseExpiredException) {
        if (mounted) {
          Navigator.of(context).pop(DatabaseExpiredException.message);
        }
        return;
      }

      final errorStr = e.toString().toLowerCase();

      // Authentication throws before the new session is persisted, so in both
      // cases below the previous account is still the active one — there is
      // nothing to roll back, only a way out of the flow to offer.
      if (errorStr.contains('module not installed')) {
        if (mounted) {
          await showModuleMissingDialog(
            context,
            actionLabel: 'Back to Configuration',
            onClose: _returnToConfiguration,
          );
        }
        return;
      }

      if (isAccessDeniedError(e)) {
        if (mounted) {
          await showAccessDeniedDialog(
            context,
            isPortalUser: isPortalUserAccessError(e),
            actionLabel: 'Back to Configuration',
            onClose: _returnToConfiguration,
          );
        }
        return;
      }

      // Handle 2FA requirement
      if (e is ServerDatabaseTwoFactorRequired ||
          errorStr.contains('two factor') ||
          errorStr.contains('2fa') ||
          errorStr.contains('null')) {
        if (mounted) {
          Navigator.push<TotpRejection>(
            context,
            MaterialPageRoute<TotpRejection>(
              builder: (_) => TotpPage(
                protocol: widget.protocol,
                serverUrl: widget.serverUrl,
                database: widget.database,
                username: _usernameController.text.trim(),
                password: _passwordController.text.trim(),
                // Lets the code screen put the previous account back and
                // return to Configuration if this one is refused, instead of
                // treating it as a fresh sign-in.
                isAddingAccount: true,
                previousAccount: _previous,
              ),
            ),
          ).then((rejection) {
            // The code screen found the database expired: same way out as a
            // password sign-in, back to the server screen.
            if (rejection == TotpRejection.databaseExpired && mounted) {
              Navigator.of(context).pop(DatabaseExpiredException.message);
            }
          });
        }
        return;
      }
      if (mounted) setState(() => _errorMessage = _mapError(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> stopBackgroundService() async {
    final service = FlutterBackgroundService();
    final isRunning = await service.isRunning();

    if (isRunning) {
      service.invoke('stopService');
      await Future.delayed(const Duration(seconds: 1));
    } else {}
  }

  String _mapError(dynamic error) {
    if (error is ServerDatabaseSignInException) return error.message;
    final errorStr = error.toString().toLowerCase();
    if (errorStr.contains('accessdenied') ||
        errorStr.contains('wrong login/password') ||
        errorStr.contains('invalid login') ||
        errorStr.contains('{code: 200') && errorStr.contains('accessdenied')) {
      return 'Incorrect username or password. Please check your login credentials.';
    } else if (errorStr.contains('html instead of json') ||
        errorStr.contains('formatexception')) {
      return 'Server configuration issue. This may not be an Odoo server or the URL is incorrect.';
    } else if (errorStr.contains('invalid login') ||
        errorStr.contains('wrong credentials')) {
      return 'Incorrect email or password. Please check your login credentials.';
    } else if (errorStr.contains('user not found') ||
        errorStr.contains('no such user')) {
      return 'User account not found. Please check your email address or contact your administrator.';
    } else if (errorStr.contains('database') &&
        errorStr.contains('not found')) {
      return 'Selected database is not available. Please choose a different database.';
    } else if (errorStr.contains('network') || errorStr.contains('socket')) {
      return 'Network connection failed. Please check your internet connection.';
    } else if (errorStr.contains('timeout')) {
      return 'Connection timed out. The server may be slow or unreachable.';
    } else if (errorStr.contains('unauthorized') || errorStr.contains('403')) {
      return 'Access denied. Your account may not have permission to access this database.';
    } else if (errorStr.contains('server') || errorStr.contains('500')) {
      return 'Server error occurred. Please try again later or contact your administrator.';
    } else if (errorStr.contains('ssl') || errorStr.contains('certificate')) {
      return 'SSL connection failed. Try using HTTP instead of HTTPS.';
    } else if (errorStr.contains('connection refused')) {
      return 'Server is not responding. Please verify the server URL and try again.';
    } else {
      return 'Login failed. Please check your credentials and server settings.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return LoginLayout(
      title: 'Add Account',
      subtitle: 'Enter your credentials to continue',
      backButton: Positioned(
        top: MediaQuery.of(context).padding.top + 8,
        left: 16,
        child: IconButton(
          tooltip: 'Back',
          icon: Icon(
            HugeIcons.strokeRoundedArrowLeft01,
            color: _isLoading ? Colors.white54 : Colors.white,
            size: 24,
          ),
          onPressed: _isLoading ? null : () => Navigator.of(context).pop(),
        ),
      ),
      child: Form(
        key: _formKey,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LoginTextField(
                controller: _usernameController,
                hint: 'Email / Username',
                prefixIcon: HugeIcons.strokeRoundedMail01,
                keyboardType: TextInputType.emailAddress,
                enabled: !_isLoading,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                validator: (value) {
                  if (value == null || value.isEmpty) {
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
                enabled: !_isLoading,
                autofillHints: const [AutofillHints.password],
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Password is required';
                  }
                  return null;
                },
                suffixIcon: IconButton(
                  icon: Icon(
                    _isPasswordVisible
                        ? HugeIcons.strokeRoundedViewOff
                        : HugeIcons.strokeRoundedView,
                    size: 20,
                    color: Colors.black54,
                  ),
                  onPressed: () =>
                      setState(() => _isPasswordVisible = !_isPasswordVisible),
                ),
              ),
              const SizedBox(height: 16),
              LoginErrorDisplay(error: _errorMessage),
              LoginButton(
                text: 'Add Account',
                isLoading: _isLoading,
                loadingWidget: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'Adding Account',
                      style: GoogleFonts.manrope(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    LoadingAnimationWidget.staggeredDotsWave(
                      color: Colors.white,
                      size: 28,
                    ),
                  ],
                ),
                onPressed: _addAccount,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
