import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive_ce/hive.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/dashboard_mo.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../Dashboard/services/app_bootstrapper.dart';
import '../../MO/pages/MoList/service/hive/models.dart';
import '../../core/company/session/company_session_manager.dart';
import '../../core/navigation/flow_navigation.dart';
import '../../core/providers/motion_provider.dart';
import '../../core/security/secure_storage_service.dart';
import '../../core/security/server_trust.dart';
import '../../core/security/session_store.dart';
import '../../core/session/previous_account.dart';
import '../../shared/utils/database_expiry.dart';
import '../../shared/widgets/access_denied_dialog.dart';
import '../../shared/widgets/module_missing_dialog.dart';
import '../services/app_install_check.dart';
import '../services/auth_service.dart';
import '../services/odoo_server_database.dart';
import '../services/storage_service.dart';
import '../services/totp_login_service.dart';

/// Why the code screen closed itself without signing anyone in, returned
/// through `Navigator.pop` so the screen that opened it decides what to show.
enum TotpRejection {
  /// The account's database has expired.
  databaseExpired,
}

/// Two-Factor Authentication (TOTP) verification screen.
///
/// Receives login credentials and server details from the previous login step,
/// answers Odoo's `/web/login/totp` challenge, and persists the resulting
/// session before navigating to the dashboard.
class TotpPage extends StatefulWidget {
  final String serverUrl;
  final String database;
  final String username;
  final String password;
  final String protocol;

  /// Whether the code was asked for while adding another account from
  /// Configuration, rather than for a fresh sign-in.
  ///
  /// It decides where a refused account (no Manufacturing module, or a user who
  /// may not use it) leaves the user: a fresh sign-in has no account to go back
  /// to and ends at the login screen, but here the account they were already
  /// using must still be there, so the flow returns to Configuration.
  final bool isAddingAccount;

  /// The account that was signed in before this one was added, put back if the
  /// new one is refused after it has already signed in.
  final PreviousAccount? previousAccount;

  const TotpPage({
    super.key,
    required this.serverUrl,
    required this.database,
    required this.username,
    required this.password,
    required this.protocol,
    this.isAddingAccount = false,
    this.previousAccount,
  });

  @override
  State<TotpPage> createState() => _TotpPageState();
}

/// State class for [TotpPage].
///
/// The challenge is answered over plain HTTP by [TotpLoginService], which is
/// why this screen is usable the instant it opens. The hidden WebView that used
/// to drive the whole flow is now only built if that handshake cannot be
/// completed — it was the cause of the long spinner on iOS, where WKWebView had
/// to download and execute Odoo's frontend asset bundles twice with caching
/// switched off before the code field became available.
///
/// Manages:
/// • Background HTTP handshake that opens the challenge
/// • TOTP submission and validation
/// • WebView fallback for servers the HTTP flow cannot drive
/// • Session persistence and module installation verification
/// • Navigation after authentication
class _TotpPageState extends State<TotpPage> {
  final _totpController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _codeFocusNode = FocusNode();
  final StorageService _storageService = StorageService();

  String? _error;
  bool _verifying = false;
  bool _isButtonEnabled = false;
  String? sessionId;

  /// The database signed in to: [TotpPage.database], or, when that is empty
  /// because the server picks its own, the one the signed-in session reports.
  late String _database = widget.database;

  /// Drives the challenge over plain HTTP. Held for the life of the screen so
  /// the handshake and the code submission reuse one connection, and so the
  /// socket is released on dispose.
  late final TotpLoginService _service = TotpLoginService(
    serverUrl: _normalizedServerUrl,
    database: widget.database,
  );

  /// Runs from [initState] and never throws: the user is typing a code from
  /// their authenticator app while it completes, so by the time they submit the
  /// challenge is almost always already open.
  late Future<void> _handshake;
  TotpChallenge? _challenge;

  /// Reason the handshake gave up, shown only if the user submits anyway.
  String? _handshakeFailure;

  // --- WebView fallback -----------------------------------------------------

  /// Only true once the HTTP handshake has failed. Nothing WebView related is
  /// created before that, so the fast path costs no browser startup at all.
  bool _useWebView = false;
  bool _webViewReady = false;

  /// Blocking overlay, fallback only — the fast path never shows one.
  bool _loading = false;
  InAppWebViewController? _webController;
  bool _credentialsInjected = false;
  Completer<void>? _webChallengeReady;

  @override
  void initState() {
    super.initState();
    _handshake = _prepareChallenge();
  }

  /// Opens the two-factor challenge in the background.
  ///
  /// Deliberately establishes a brand new session with no cookie jar behind it,
  /// so a previously enrolled trusted device cannot skip the challenge this
  /// screen exists to enforce.
  Future<void> _prepareChallenge() async {
    try {
      final challenge = await _service.beginChallenge(
        username: widget.username.trim(),
        password: widget.password,
      );
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _handshakeFailure = null;
      });
    } on TotpCredentialsRejected catch (e) {
      if (!mounted) return;
      setState(() {
        _handshakeFailure = e.message;
        _error = e.message;
      });
    } on TotpNotRequired catch (e) {
      // Two-factor turned out not to be configured for this account, so the
      // credentials Odoo already accepted are all there is to check.
      if (!mounted) return;
      setState(() => _verifying = true);
      await _completeLogin(e.sessionId);
      if (mounted) setState(() => _verifying = false);
    } catch (_) {
      // Anything else — an unrecognised login page, a proxy that refuses
      // non-browser clients, a transport failure — hands the flow to the
      // WebView rather than leaving a 2FA user unable to sign in.
      await _enableWebViewFallback();
    }
  }

  Future<void> _enableWebViewFallback() async {
    if (!mounted || _useWebView) return;
    setState(() {
      _useWebView = true;
      _loading = true;
      _webChallengeReady = Completer<void>();
    });

    try {
      await CookieManager.instance().deleteCookies(
        url: WebUri(_normalizedServerUrl),
      );
    } catch (_) {
      // Not fatal: the session is verified against the server further down
      // (see _completeLogin), so cookies that couldn't be cleared cannot turn
      // into a false pass on their own.
    }
    if (!mounted) return;
    setState(() => _webViewReady = true);
  }

  /// Builds the TOTP verification screen UI.
  ///
  /// Includes:
  /// • Background styling
  /// • TOTP input form, interactive from the first frame
  /// • Hidden WebView, only when the HTTP handshake could not be used
  /// • Loading overlay during the WebView fallback
  /// • Back navigation control
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final busy = _loading || _verifying;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: Center(
              child: Container(
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[950] : Colors.grey[50],
                  image: DecorationImage(
                    image: const AssetImage('assets/background.png'),
                    fit: BoxFit.cover,
                    colorFilter: ColorFilter.mode(
                      isDark ? Colors.black : Colors.white,
                      BlendMode.dstATop,
                    ),
                  ),
                ),
              ),
            ),
          ),

          if (_webViewReady)
            Positioned.fill(
              // A transparent WebView sitting over the form must never take a
              // tap or pull up its own keyboard on top of the code field.
              child: IgnorePointer(
                child: Opacity(opacity: 0.0, child: _buildHiddenWebView()),
              ),
            ),

          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              bottom: false,
              child: IgnorePointer(
                ignoring: busy,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    borderRadius: BorderRadius.circular(32),
                    child: Container(
                      height: 64,
                      width: 64,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.arrow_back_ios,
                        color: busy ? Colors.white54 : Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildHeader(),
                const SizedBox(height: 20),
                _buildForm(),
              ],
            ),
          ),

          if (_loading)
            Container(
              color: isDark ? Colors.black54 : Colors.white70,
              child: Center(
                child: LoadingAnimationWidget.fourRotatingDots(
                  color: Theme.of(context).colorScheme.primary,
                  size: 60,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Hidden browser used only by the fallback path.
  ///
  /// It replays the login form the way the whole screen used to: load
  /// `/web/login`, fill in the credentials, and wait for Odoo to serve the
  /// challenge page.
  Widget _buildHiddenWebView() {
    return InAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri('$_normalizedServerUrl/web/login?db=${widget.database}'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        cacheEnabled: false,
        clearCache: true,
        userAgent:
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
            "(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
        useHybridComposition: true,
        // The page only ever loads from the server: no local files, and no
        // plain-HTTP parts inside an https page.
        allowContentAccess: false,
        allowFileAccess: false,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
        forceDark: ForceDark.AUTO,
        disableDefaultErrorPage: true,
      ),
      onWebViewCreated: (controller) {
        _webController = controller;
      },
      onReceivedServerTrustAuthRequest: (controller, challenge) async {
        return ServerTrustAuthResponse(
          action: await _mayProceed(challenge.protectionSpace)
              ? ServerTrustAuthResponseAction.PROCEED
              : ServerTrustAuthResponseAction.CANCEL,
        );
      },
      shouldOverrideUrlLoading: (controller, navigationAction) async {
        return NavigationActionPolicy.ALLOW;
      },
      onReceivedError: (controller, request, errorResponse) {},
      onLoadStop: (controller, url) async {
        final path = url?.path ?? '';
        final query = url?.queryParameters ?? const {};

        if (path.startsWith('/web/database/selector') ||
            path.startsWith('/web/database/manager')) {
          await _handleDatabaseSelector();
          return;
        }

        if (path.startsWith('/web/login') && !_credentialsInjected) {
          await Future.delayed(const Duration(milliseconds: 800));
          await _injectCredentials();
          return;
        }

        if (path.startsWith('/web/login/totp') ||
            query.containsKey('totp_token')) {
          if (mounted) setState(() => _loading = false);
          if (_webChallengeReady?.isCompleted == false) {
            _webChallengeReady!.complete();
          }
          // The code field the user types into is the Flutter one; focusing
          // the hidden page's input here would fight it for the keyboard.
          if (mounted) _codeFocusNode.requestFocus();
        }
      },
    );
  }

  /// Whether the hidden page may load from [server].
  ///
  /// iOS asks about every certificate, with no error (or `UNSPECIFIED`) for a
  /// valid one; Android asks only about refused ones, always with an error. A
  /// certificate the system accepts is fine; any other must have been approved
  /// by the user for this server ([ServerTrust]), who is asked if it was not.
  Future<bool> _mayProceed(URLProtectionSpace server) async {
    final error = server.sslError;
    if (error == null || error.code == SslErrorType.UNSPECIFIED) return true;
    final der = server.sslCertificate?.x509Certificate?.encoded;
    if (der == null) return false;
    final port = server.port ?? 443;
    return ServerTrust.isApproved(der, server.host, port) ||
        await ServerTrust.ask(host: server.host, port: port, der: der);
  }

  /// Leaves an add-account flow whose account was refused: pops this code
  /// screen and the two beneath it (credentials, server address), back to the
  /// Configuration screen the flow was started from.
  void _returnToConfiguration() {
    if (!mounted) return;
    popFlowScreens(context, 3);
  }

  /// Validates and submits the entered code.
  ///
  /// Waits on the background handshake — normally long finished — and then
  /// answers the challenge over HTTP, or through the hidden WebView when the
  /// fallback is in play.
  Future<void> _submitTotp() async {
    if (_verifying) return;

    final totp = _totpController.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(totp)) {
      setState(() => _error = 'Please enter a valid 6-digit code');
      return;
    }

    setState(() {
      _verifying = true;
      _error = null;
    });

    try {
      await _handshake;
      if (!mounted) return;

      if (_challenge != null) {
        await _submitOverHttp(totp);
      } else if (_useWebView) {
        await _submitOverWebView(totp);
      } else if (mounted) {
        setState(
          () => _error =
              _handshakeFailure ??
              'Could not start verification. Please go back and try again.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Authentication failed. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  /// Fast path: two small form posts, no browser involved.
  Future<void> _submitOverHttp(String totp) async {
    try {
      final session = await _service.submitCode(
        challenge: _challenge!,
        code: totp,
      );
      await _completeLogin(session);
    } on TotpCodeRejected catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      // The challenge may have expired along with its CSRF token, so it is
      // reopened in the background and the user simply enters the next code.
      _challenge = null;
      _handshake = _prepareChallenge();
      if (mounted) {
        setState(
          () => _error =
              'Verification could not be completed. Please enter a new code.',
        );
      }
    }
  }

  /// Fallback path: submits the code through the hidden login page.
  ///
  /// Handles:
  /// • Form submission via DOM scripting
  /// • Login success detection via DOM and cookies
  /// • Handing the resulting session to [_completeLogin]
  Future<void> _submitOverWebView(String totp) async {
    final ready = _webChallengeReady;
    if (ready != null && !ready.isCompleted) {
      try {
        await ready.future.timeout(const Duration(seconds: 45));
      } on TimeoutException {
        if (mounted) {
          setState(
            () => _error = 'The server took too long to respond. Try again.',
          );
        }
        return;
      }
    }

    final controller = _webController;
    if (controller == null) {
      if (mounted) setState(() => _error = 'Login failed. Please try again.');
      return;
    }

    await controller.evaluateJavascript(
      source:
          """
  (function() {
    let input = document.querySelector(
      'input[name="totp_token"], input[autocomplete="one-time-code"], input[type="text"][maxlength="6"], input[type="number"][maxlength="6"]'
    );
    if (!input) return "totp_input_not_found";

    // Set value and dispatch full input events
    input.focus();
    input.value = '$totp';
    ['input', 'change', 'keydown', 'keyup', 'keypress'].forEach(eventType => {
      input.dispatchEvent(new KeyboardEvent(eventType, {key: 'Enter', bubbles: true, cancelable: true}));
    });

    // "Remember this device" is never enrolled on the user's behalf: letting
    // Odoo skip the challenge on a future login would mean a session no code
    // was ever checked against.
    const trustCheckbox = document.querySelector('input[name="trust_device"], input[type="checkbox"], [name="trust"]');
    if (trustCheckbox && trustCheckbox.checked) {
      trustCheckbox.checked = false;
      trustCheckbox.dispatchEvent(new Event('change', {bubbles: true}));
    }

    // Submit form
    const form = input.closest('form') || document.querySelector('form[action*="/web/login"]');
    if (form) {
      const btn = form.querySelector('button[type="submit"], button.btn-primary, button[name="submit"], button.btn-block');
      if (btn) {
        btn.click();
      } else {
        form.submit();  // Fallback to native submit
      }
      return "totp_submitted";
    }
    return "form_not_found";
  })();
  """,
    );

    await Future.delayed(const Duration(seconds: 2));

    for (int i = 0; i < 20; i++) {
      final isLoggedIn = await controller.evaluateJavascript(
        source: """
    (function() {
      const userMenu = document.querySelector('.o_user_menu, .oe_topbar_avatar, .o_apps_switcher, [data-menu="account"]');
      const webClient = document.querySelector('.o_web_client, .o_action_manager');
      const error = document.querySelector('.alert-danger, .o_error_dialog');
      if (userMenu || webClient) return true;
      if (error) return 'error';
      return false;
    })();
    """,
      );
      if (isLoggedIn == 'error') {
        if (mounted) {
          setState(
            () => _error = "Invalid code or login failed. Please try again.",
          );
        }
        return;
      }
      // The loop used to run all twenty rounds even once the dashboard was
      // up, so an accepted code still sat on the spinner for ten seconds.
      if (isLoggedIn == true) break;
      await Future.delayed(const Duration(milliseconds: 500));
    }

    // The session cookie arrives with the response that rendered the page
    // detected above, so this only lets that page settle.
    await Future.delayed(const Duration(seconds: 1));

    final currentUrl = await controller.getUrl();
    if (currentUrl == null) {
      if (mounted) setState(() => _error = "Login failed or invalid TOTP.");
      return;
    }
    final urlStr = currentUrl.toString();
    final path = currentUrl.path;

    final cookies = await CookieManager.instance().getCookies(url: currentUrl);
    final sessionCookie = cookies.firstWhere(
      (c) => c.name == 'session_id',
      orElse: () => Cookie(name: '', value: ''),
    );

    final isSuccess =
        sessionCookie.value.length > 20 &&
        (urlStr.contains('/web') || path.startsWith('/odoo')) &&
        !urlStr.contains('/login') &&
        !urlStr.contains('/totp');

    if (!isSuccess) {
      if (mounted) {
        setState(
          () => _error = 'Invalid code or login failed. Please try again.',
        );
      }
      return;
    }

    await _completeLogin(sessionCookie.value);
  }

  /// Persists the authenticated session, verifies the backend modules, and
  /// moves on to the dashboard.
  Future<void> _completeLogin(String session) async {
    sessionId = session;

    final saved = await _saveSessionData(session);
    if (!saved || !mounted) return;

    final isInstalled = await AppInstallCheck().checkRequiredModules();
    if (!mounted) return;

    if (!isInstalled) {
      final previous = widget.previousAccount;
      if (widget.isAddingAccount && previous != null) {
        // Added from Configuration: this account has already replaced the
        // stored session, so forget it and sign the account the user was using
        // back in. Wiping local state and sending them to the login screen
        // (what a fresh sign-in does) would also have logged out every other
        // saved account.
        await previous.restore(
          addedUrl: _normalizedServerUrl,
          addedDatabase: _database,
        );
        if (!mounted) return;
        await showModuleMissingDialog(
          context,
          actionLabel: 'Back to Configuration',
          onClose: _returnToConfiguration,
        );
        return;
      }

      await _wipeLocalState();
      if (!mounted) return;
      Navigator.pushNamedAndRemoveUntil(context, '/login', (route) => false);
      if (mounted) showModuleMissingDialog(context);
      return;
    }

    final motion = Provider.of<MotionProvider>(context, listen: false);
    // Awaited so the dashboard opens with the company selector already
    // filled instead of showing "No companies".
    await AppBootstrapper.reloadAppBlocs(context);
    if (!mounted) return;
    final dashboard = PageRouteBuilder<void>(
      pageBuilder: (_, __, ___) => const DashboardMoPage(),
      transitionDuration: motion.reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 300),
      transitionsBuilder: (_, a, __, c) => FadeTransition(opacity: a, child: c),
    );
    if (widget.isAddingAccount) {
      // Same as the password path of Add Account: the whole flow is done, and
      // the Configuration screen beneath it belongs to the previous account, so
      // none of it may stay underneath the new dashboard.
      Navigator.pushAndRemoveUntil(context, dashboard, (route) => false);
    } else {
      Navigator.pushReplacement(context, dashboard);
    }
  }

  /// Clears everything tied to the signed-in account, keeping only the two
  /// preferences that describe the app rather than the user.
  Future<void> _wipeLocalState() async {
    final prefs = await SharedPreferences.getInstance();
    final urlHistory = prefs.getStringList('urlHistory') ?? [];
    final isGetStarted = prefs.getBool('hasSeenGetStarted') ?? false;

    await OdooServerDatabase.clearPreferencesKeepingDatabases(prefs);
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
  }

  /// Server URL in the canonical `protocol + host` form used everywhere an
  /// account's identity is stored or compared (`storage_service.dart`'s
  /// `saveAccount`/`getAccounts`, `configuration.dart`'s active-account
  /// filter). Without this, this screen persisted `widget.serverUrl` exactly
  /// as typed — no `https://` prefix, since that lives in `widget.protocol`
  /// — while the non-2FA login path always saved a protocol-prefixed URL for
  /// the very same server. That mismatch made the two logins look like two
  /// different accounts: duplicated entries, and the active account failing
  /// to be recognised as already signed in.
  String get _normalizedServerUrl {
    String finalProtocol = widget.protocol;
    String finalUrl = widget.serverUrl.trim();

    if (finalUrl.startsWith('https://')) {
      finalProtocol = 'https://';
      finalUrl = finalUrl.replaceFirst('https://', '');
    } else if (finalUrl.startsWith('http://')) {
      finalProtocol = 'http://';
      finalUrl = finalUrl.replaceFirst('http://', '');
    }

    return '$finalProtocol$finalUrl';
  }

  /// Stops running background service if active.
  ///
  /// Ensures background tasks do not persist after logout/reset flows.
  Future<void> stopBackgroundService() async {
    final service = FlutterBackgroundService();
    final isRunning = await service.isRunning();

    if (isRunning) {
      service.invoke('stopService');
      await Future.delayed(const Duration(seconds: 1));
    }
  }

  /// Saves server login history to SharedPreferences.
  ///
  /// Maintains last 10 unique server + protocol entries
  /// along with database and username mapping.
  Future<void> _saveUrlHistory({
    required String protocol,
    required String url,
    required String database,
    required String username,
  }) async {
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

  /// Saves authenticated session data to local storage and secure storage.
  ///
  /// Stores:
  /// • Session ID
  /// • User login info
  /// • Server and database details
  /// • Login timestamp
  /// • Account cache for multi-account support
  ///
  /// Returns `true` only when the session was accepted by the server and
  /// persisted; on failure the reason is already in [_error].
  Future<bool> _saveSessionData(String session) async {
    try {
      final normalizedUrl = _normalizedServerUrl;

      // Empty when the server picks its own database (its list is hidden):
      // the signed-in session tells which one it is.
      if (_database.isEmpty) {
        final sessionDb = (await AuthService().getSessionInfo(
          normalizedUrl,
          session,
        ))['db'];
        if (sessionDb is! String || sessionDb.isEmpty) {
          throw Exception('The server did not report its database.');
        }
        _database = sessionDb;
      }

      final success = await CompanySessionManager.loginAndSaveSession(
        serverUrl: normalizedUrl,
        database: _database,
        userLogin: widget.username.trim(),
        password: widget.password.trim(),
        existingSessionId: session,
      );

      if (!success) {
        if (mounted) {
          setState(
            () => _error = 'Invalid code or login failed. Please try again.',
          );
        }
        return false;
      }

      // The history entry is what prefills the login screen next time, so it
      // has to be the login — it used to be handed the password, which both
      // broke the prefill and left the credential sitting in plain
      // SharedPreferences.
      await _saveUrlHistory(
        protocol: widget.protocol,
        url: normalizedUrl,
        database: _database,
        username: widget.username.trim(),
      );

      final current = await CompanySessionManager.getCurrentSession();
      await _storageService.saveAccount({
        'userName': current?.userName,
        'userLogin': current?.userLogin,
        'userId': current?.userId,
        'sessionId': current?.sessionId,
        'serverVersion': current?.serverVersion,
        'userLang': current?.userLang,
        'partnerId': current?.partnerId,
        'userTimezone': current?.userTimezone,
        'companyId': current?.companyId,
        'companyName': current?.companyName,
        'isSystem': current?.isSystem,
        'version': current?.version,
        'allowedCompanyIds': current?.allowedCompanyIds,
        'url': normalizedUrl,
        'database': _database,
        'image': '',
      });

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('logoutAction');
      await SessionStore.saveCurrent(session);
      await prefs.setString('username', widget.username);
      await prefs.setString('url', normalizedUrl);
      await prefs.setString('database', _database);
      await prefs.setBool('logoutAction', false);
      await prefs.setBool('isLoggedIn', true);
      await prefs.setString('lastUsername', widget.username.trim());
      await prefs.setInt(
        'loginTimestamp',
        DateTime.now().millisecondsSinceEpoch,
      );

      return true;
    } catch (e) {
      // Nothing was persisted — authentication throws before the session is
      // saved — so there is nothing to undo: the screen just closes and the one
      // that opened it decides what to show. Matched on the type, ahead of the
      // text checks below.
      if (e is DatabaseExpiredException) {
        if (mounted) Navigator.of(context).pop(TotpRejection.databaseExpired);
        return false;
      }

      // Authentication throws before the session is saved, so for an account
      // being added the previous one is still the stored session: there is
      // nothing to restore, only the way back to Configuration to offer.
      if (e.toString().toLowerCase().contains('module not installed')) {
        if (widget.isAddingAccount) {
          if (mounted) {
            await showModuleMissingDialog(
              context,
              actionLabel: 'Back to Configuration',
              onClose: _returnToConfiguration,
            );
          }
          return false;
        }

        await _wipeLocalState();
        if (mounted) {
          Navigator.pushNamedAndRemoveUntil(
            context,
            '/login',
            (route) => false,
          );
          if (mounted) showModuleMissingDialog(context);
        }
        return false;
      }

      // Nothing was persisted — authentication throws before the session is
      // saved — so a fresh sign-in is simply sent back to the login screen with
      // a blocking dialog explaining why, and an added account back to
      // Configuration.
      if (isAccessDeniedError(e)) {
        if (mounted) {
          if (widget.isAddingAccount) {
            await showAccessDeniedDialog(
              context,
              isPortalUser: isPortalUserAccessError(e),
              actionLabel: 'Back to Configuration',
              onClose: _returnToConfiguration,
            );
            return false;
          }

          await showAccessDeniedDialog(
            context,
            isPortalUser: isPortalUserAccessError(e),
          );
          if (mounted) {
            Navigator.pushNamedAndRemoveUntil(
              context,
              '/login',
              (route) => false,
            );
          }
        }
        return false;
      }

      if (mounted) {
        setState(
          () => _error = 'Invalid code or login failed. Please try again.',
        );
      }
      return false;
    }
  }

  /// Injects login credentials into the fallback WebView's login form.
  ///
  /// Automatically fills:
  /// • Username
  /// • Password
  /// • Database selection
  /// Then submits login form programmatically.
  Future<void> _injectCredentials() async {
    if (_credentialsInjected) return;

    final safeUser = jsonEncode(widget.username);
    final safePass = jsonEncode(widget.password);
    final safeDb = jsonEncode(widget.database);

    final result = await _webController?.evaluateJavascript(
      source:
          """
      (function() {
        const login = document.querySelector('input[name="login"], input[type="email"]');
        const password = document.querySelector('input[name="password"]');
        const db = document.querySelector('input[name="db"], select[name="db"]');
        const form = document.querySelector('form[action*="/web/login"]');

        if (!login || !password || !form) return "missing";

        login.value = $safeUser;
        password.value = $safePass;
        if (db) {
          if (db.tagName === 'INPUT') db.value = $safeDb;
          else db.value = $safeDb;
        }

        const btn = form.querySelector('button[type="submit"]');
        if (btn) btn.click();
        else form.requestSubmit();

        return "submitted";
      })();
    """,
    );

    if (result == "submitted") {
      _credentialsInjected = true;
    }
  }

  /// Handles database selection page inside the fallback WebView.
  ///
  /// Selects provided database and submits form automatically.
  Future<void> _handleDatabaseSelector() async {
    await _webController?.evaluateJavascript(
      source:
          """
      const select = document.querySelector('select[name="db"]');
      if (select) {
        select.value = '${widget.database}';
        const btn = document.querySelector('button[type="submit"]');
        if (btn) btn.click();
      }
    """,
    );
  }

  /// Builds TOTP screen header.
  ///
  /// Displays:
  /// • Two-factor authentication icon
  /// • Title and description
  /// • Server URL information (if available)
  Widget _buildHeader() {
    return Column(
      children: [
        Icon(
          HugeIcons.strokeRoundedTwoFactorAccess,
          color: Colors.white,
          size: 48,
        ),
        const SizedBox(height: 24),
        Text(
          'Two-factor Authentication',
          style: GoogleFonts.montserrat(
            fontWeight: FontWeight.w600,
            color: Colors.white,
            fontSize: 25,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        Text(
          'To login, enter below the six-digit authentication code provided by your Authenticator app.',
          style: GoogleFonts.montserrat(
            fontSize: 14,
            color: Colors.white70,
            height: 1.4,
          ),
          textAlign: TextAlign.center,
        ),
        if (widget.serverUrl.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Server: ${widget.serverUrl}',
            style: GoogleFonts.manrope(
              fontSize: 12,
              color: Colors.white60,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  /// Builds TOTP input form and authenticate button.
  ///
  /// Includes:
  /// • TOTP validation
  /// • Error message display
  /// • Button loading state during verification
  Widget _buildForm() {
    final inputEnabled = !_loading && !_verifying;

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _totpController,
            focusNode: _codeFocusNode,
            // The field is live from the first frame now that nothing has to
            // load before the code can be entered.
            autofocus: true,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.oneTimeCode],
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            enabled: inputEnabled,
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'TOTP is required';
              }
              return null;
            },
            onFieldSubmitted: (_) {
              if (_isButtonEnabled && !_verifying) _submitTotp();
            },
            onChanged: (value) {
              setState(() {
                _isButtonEnabled = value.trim().isNotEmpty;
                _formKey.currentState?.validate();
                if (_error != null) _error = null;
              });
            },
            cursorColor: Colors.black,
            style: GoogleFonts.manrope(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              color: Colors.black,
            ),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'Enter TOTP Code',
              hintStyle: GoogleFonts.manrope(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: Colors.black.withValues(alpha: .4),
              ),
              prefixIcon: const Icon(HugeIcons.strokeRoundedSmsCode, size: 20),
              prefixIconColor: WidgetStateColor.resolveWith(
                (states) => states.contains(WidgetState.disabled)
                    ? Colors.black26
                    : Colors.black54,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 16,
              ),
              errorStyle: const TextStyle(color: Colors.white),
              errorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.red[900]!, width: 1.0),
              ),
              focusedErrorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Colors.white, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 10),

          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            height: _error != null ? 48 : 0,
            child: _error != null
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(
                          HugeIcons.strokeRoundedAlertCircle,
                          color: Colors.white,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: GoogleFonts.manrope(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : null,
          ),

          const SizedBox(height: 20),

          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: (_verifying || !_isButtonEnabled) ? null : _submitTotp,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                disabledForegroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _verifying
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Authenticating',
                          style: GoogleFonts.manrope(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 12),
                        LoadingAnimationWidget.staggeredDotsWave(
                          color: Colors.white,
                          size: 28,
                        ),
                      ],
                    )
                  : Text(
                      'Authenticate',
                      style: GoogleFonts.manrope(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// Releases WebView controller and input controllers.
  ///
  /// Prevents memory leaks by disposing active controllers.
  @override
  void dispose() {
    _service.close();
    _webController?.dispose();
    _codeFocusNode.dispose();
    _totpController.dispose();
    super.dispose();
  }
}
