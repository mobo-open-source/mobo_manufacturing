import 'dart:async';

import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../LoginPage/models/session_model.dart';
import '../../LoginPage/services/odoo_server_database.dart';
import '../../LoginPage/services/storage_service.dart';
import '../../shared/utils/database_expiry.dart';
import '../company/services/connectivity_service.dart';
import '../company/session/company_session_manager.dart';
import '../security/secure_storage_service.dart';
import '../security/session_store.dart';
import 'user_scoped_cache.dart';

/// Outcome of an attempted account switch.
class AccountSwitchResult {
  final bool success;

  /// User facing explanation, only set when [success] is false.
  final String? message;

  const AccountSwitchResult.success() : success = true, message = null;

  const AccountSwitchResult.failure(this.message) : success = false;
}

/// Moves the app from one saved account to another.
///
/// Switching is not just "write the new session to prefs": the Odoo client and
/// session are cached in static fields, the company context lives in a third
/// set of preference keys, and master data sits in shared Hive boxes. Repointing
/// only one of them leaves the app authenticated as the previous user, which is
/// why this all lives behind a single entry point ([switchTo]).
class AccountSwitcher {
  const AccountSwitcher._();

  static final StorageService _storage = StorageService();

  /// Preferences that belong to the device rather than to an account and so
  /// survive [signOut] — appearance, accessibility, onboarding and the server
  /// history used to prefill the login form.
  ///
  /// App Lock (`biometricEnabled`) is deliberately not here: it guards a signed
  /// in session, so signing out turns it off, and whoever signs in next
  /// switches it on again for themselves from Settings.
  static const _devicePrefKeys = <String>[
    'urlHistory',
    'hasSeenGetStarted',
    'theme_mode',
    'darkMode',
    'reduceMotion',
    'showOverviewSmartTab',
    'showProductMoveSmartTab',
    'showTraceabilitySmartTab',
    'enableManufacturingDeadline',
    'enableOrderDate',
    'language',
    'currency',
    'timezone',
  ];

  /// Makes [account] — an entry from the stored `loggedInAccounts` list — the
  /// active account.
  ///
  /// The stored session id can have expired on the server since the account was
  /// added, so the new session is verified with one cheap authenticated call.
  /// A session the server has ended is not replaced by a password sign-in (the
  /// user may have logged it out in Odoo on purpose): the previous account is
  /// restored, so the app is never left pointing at a dead session.
  static Future<AccountSwitchResult> switchTo(
    Map<String, dynamic> account,
  ) async {
    final url = (account['url'] as String?)?.trim() ?? '';
    final database = (account['database'] as String?)?.trim() ?? '';

    if (url.isEmpty || database.isEmpty) {
      return const AccountSwitchResult.failure(
        'This saved account is missing its server details. Please add it again.',
      );
    }

    final previous = await _snapshotActiveAccount();

    await _activate(account);

    try {
      if (await _isSessionLive(url)) {
        // A saved session that is still alive never goes through
        // `authenticate`, which is where an expired database is caught for a
        // fresh sign-in, so it needs its own check.
        if (await _isDatabaseExpired()) throw const DatabaseExpiredException();
        await _rememberRefreshedSession(account);
        await OdooServerDatabase.rememberDatabase(url, database);
        return const AccountSwitchResult.success();
      }
    } on DatabaseExpiredException {
      // Rolled back like any failed switch: the user stays on the account they
      // were using, and the screen shows this message in a snackbar.
      if (previous != null) await _activate(previous);
      return const AccountSwitchResult.failure(
        DatabaseExpiredException.message,
      );
    }

    if (previous != null) await _activate(previous);

    return const AccountSwitchResult.failure(
      'Could not sign in as this account — its saved session has expired. '
      'Please add the account again.',
    );
  }

  /// Ends the active session and clears everything tied to it.
  ///
  /// Device preferences ([_devicePrefKeys]) are read back afterwards so logging
  /// out does not silently reset the user's theme or accessibility choices.
  ///
  /// The saved-accounts list goes with the rest of the preferences, so by
  /// default every saved account is forgotten. With [keepOtherAccounts] only
  /// the active account is: the others stay in the list, with their saved
  /// passwords (this method only ever deletes the active account's).
  ///
  /// Every session the device forgets is ended on the server too, under the
  /// id Odoo last rotated it to: otherwise it stays live in Odoo's Devices
  /// list with nothing left on the device to use or end it. [endServerSession]
  /// is false when the server has already ended the active one.
  static Future<void> signOut({
    bool keepOtherAccounts = false,
    bool endServerSession = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final ending = <Map<String, String>>[
      if (endServerSession)
        {
          'url': prefs.getString('url') ?? '',
          'database': prefs.getString('database') ?? '',
          'sessionId': await CompanySessionManager.liveSessionId(),
        },
    ];

    /// The saved password only exists to refresh *this* session, so it goes with
    /// it — leaving it in the keychain after an explicit sign-out would keep a
    /// credential around for an account the app no longer knows about.
    final url = prefs.getString('url') ?? '';
    final database = prefs.getString('database') ?? '';
    final userLogin = prefs.getString('userLogin') ?? '';
    if (url.isNotEmpty && database.isNotEmpty && userLogin.isNotEmpty) {
      await SecureStorageService().deletePassword(
        url: url,
        database: database,
        username: userLogin,
      );
    }

    final preserved = <String, Object>{};
    for (final key in _devicePrefKeys) {
      final value = prefs.get(key);
      if (value != null) preserved[key] = value;
    }

    final otherAccounts = keepOtherAccounts
        ? (await _storage.getAccounts())
              .where(
                (a) =>
                    !(a['url'] == url &&
                        a['database'] == database &&
                        a['userLogin'] == userLogin),
              )
              .toList()
        : const <Map<String, dynamic>>[];

    if (!keepOtherAccounts) {
      for (final account in await _storage.getAccounts()) {
        final sameAsActive =
            account['url'] == url &&
            account['database'] == database &&
            account['userLogin'] == userLogin;
        if (sameAsActive) continue;
        ending.add({
          'url': (account['url'] as String?) ?? '',
          'database': (account['database'] as String?) ?? '',
          'sessionId': (account['sessionId'] as String?) ?? '',
        });
      }
    }

    await UserScopedCache.clearInMemory();
    await UserScopedCache.clearOfflineBoxes();
    await OdooServerDatabase.clearPreferencesKeepingDatabases(prefs);

    for (final entry in preserved.entries) {
      await _restorePref(prefs, entry.key, entry.value);
    }
    for (final account in otherAccounts) {
      await _storage.saveAccount(account);
    }

    await CompanySessionManager.clearSessionCache();

    // Fired and not awaited: a slow or unreachable server must not hold up
    // the sign-out itself.
    for (final session in ending) {
      unawaited(
        CompanySessionManager.endServerSession(
          url: session['url']!,
          database: session['database']!,
          sessionId: session['sessionId']!,
        ),
      );
    }
  }

  /// Points every layer of the app at [account].
  ///
  /// Order matters: the outgoing account's caches are dropped *before* the new
  /// identity is written, so nothing can read a half switched state, and the
  /// session cache is rebuilt from prefs *after*, so the next RPC uses the new
  /// credentials instead of the still cached client.
  static Future<void> _activate(Map<String, dynamic> account) async {
    await _stopBackgroundSync();
    await UserScopedCache.clear();
    await CompanySessionManager.clearSessionCache();

    final url = (account['url'] as String?)?.trim() ?? '';
    final database = (account['database'] as String?)?.trim() ?? '';
    final userLogin = (account['userLogin'] as String?)?.trim() ?? '';

    await _storage.saveSession(
      SessionModel(
        sessionId: (account['sessionId'] as String?) ?? '',
        userName: account['userName'] as String?,
        userLogin: account['userLogin'] as String?,
        userId: _asInt(account['userId']),
        serverVersion: account['serverVersion'] as String?,
        userLang: account['userLang'] as String?,
        partnerId: _asInt(account['partnerId']),
        userTimezone: account['userTimezone'] as String?,
        companyId: _asInt(account['companyId']),
        companyName: account['companyName'] as String?,
        isSystem: account['isSystem'] == true,
        // Accounts saved by older builds carry no major version; deriving it
        // from the server version string keeps version gated behaviour (Odoo 18
        // `has_group` signatures, for one) working after the switch.
        version:
            _asInt(account['version']) ??
            _majorVersion(account['serverVersion'] as String?),
        allowedCompanyIds: _asIntList(account['allowedCompanyIds']),
      ),
    );

    await _storage.saveLoginState(
      isLoggedIn: true,
      database: database,
      url: url,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selectedDatabase', database);
    if (userLogin.isNotEmpty) {
      await prefs.setString('lastUsername', userLogin);
    }

    ConnectivityService.instance.setCurrentServerUrl(url);
    await CompanySessionManager.forceRefreshFromPrefs();
  }

  /// Stops the background sync isolate.
  ///
  /// It refreshes the Hive master data using whatever session is stored, so a
  /// run still in flight would repopulate the boxes with the outgoing account's
  /// products and work centers moments after they were cleared. The dashboard
  /// restarts it on mount, by which point the new session is in place.
  static Future<void> _stopBackgroundSync() async {
    final service = FlutterBackgroundService();
    if (await service.isRunning()) {
      service.invoke('stopService');
      await Future.delayed(const Duration(milliseconds: 600));
    }
  }

  /// Reads the currently active account back out of prefs, so a failed switch
  /// can be rolled back.
  static Future<Map<String, dynamic>?> _snapshotActiveAccount() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('isLoggedIn') ?? false)) return null;

    final url = prefs.getString('url') ?? '';
    final database = prefs.getString('database') ?? '';
    final sessionId = await SessionStore.current();
    if (url.isEmpty || database.isEmpty || sessionId.isEmpty) return null;

    return <String, dynamic>{
      'sessionId': sessionId,
      'userName': prefs.getString('userName'),
      'userLogin': prefs.getString('userLogin'),
      'userId': prefs.getInt('userId'),
      'serverVersion': prefs.getString('serverVersion'),
      'userLang': prefs.getString('userLang'),
      'partnerId': prefs.getInt('partnerId'),
      'userTimezone': prefs.getString('userTimezone'),
      'companyId': prefs.getInt('companyId'),
      'companyName': prefs.getString('company_name'),
      'isSystem': prefs.getBool('isSystem') ?? false,
      'version': prefs.getInt('version'),
      'allowedCompanyIds': prefs.getStringList('allowed_company_ids'),
      'url': url,
      'database': database,
    };
  }

  /// Confirms the freshly activated session can actually talk to the server.
  ///
  /// `safeCallKwWithoutCompany` re-authenticates from the saved password on an
  /// auth error and retries once, so reaching the `catch` means the stored
  /// credentials no longer work.
  ///
  /// Reachability is checked up front and, when it fails, the session is taken
  /// on trust: an offline user switching accounts should land on their (cached)
  /// dashboard, not be told their session expired. The same failure has to be
  /// caught here rather than relying on the exception types, because
  /// `getClientEnsured` swallows both and falls back to an unauthenticated
  /// client whose error looks like any other.
  static Future<bool> _isSessionLive(String url) async {
    final session = await CompanySessionManager.getCurrentSession();
    final userId = session?.userId ?? 0;
    if (userId == 0) return false;

    try {
      await ConnectivityService.instance.ensureInternetOrThrow();
      await ConnectivityService.instance.ensureServerReachable(url);
    } catch (_) {
      return true;
    }

    try {
      // An ended session must fail the switch, not sign the user out of the
      // account they are switching away from.
      final result = await CompanySessionManager.withoutEndingSession(
        () => CompanySessionManager.safeCallKwWithoutCompany({
          'model': 'res.users',
          'method': 'read',
          'args': [
            [userId],
            ['id'],
          ],
          'kwargs': {},
        }),
      );
      return result is List && result.isNotEmpty;
    } on NoInternetException {
      return true;
    } on ServerUnreachableException {
      return true;
    } on DatabaseExpiredException {
      // The re-login above found the database expired — not an expired
      // session, which the catch-all below would report it as.
      rethrow;
    } catch (_) {
      return false;
    }
  }

  /// Whether the database of the session that was just activated has expired.
  ///
  /// Reads from the activated session's own client and fails open: offline, a
  /// timeout or any error counts as "not expired".
  static Future<bool> _isDatabaseExpired() async {
    try {
      return await DatabaseExpiry.isExpired(
        await CompanySessionManager.getClientEnsured(),
      );
    } catch (_) {
      return false;
    }
  }

  /// Writes the (possibly re-authenticated) session back into the account list.
  ///
  /// Without this the stored entry keeps the session id captured when the
  /// account was added, so every future switch pays for a silent re-login.
  static Future<void> _rememberRefreshedSession(
    Map<String, dynamic> account,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final sessionId = await SessionStore.current();

    await _storage.saveAccount({
      ...account,
      'sessionId': sessionId.isEmpty ? account['sessionId'] : sessionId,
      'userId': prefs.getInt('userId') ?? account['userId'],
      'partnerId': prefs.getInt('partnerId') ?? account['partnerId'],
      'companyId': prefs.getInt('companyId') ?? account['companyId'],
      'companyName': prefs.getString('company_name') ?? account['companyName'],
      'serverVersion':
          prefs.getString('serverVersion') ?? account['serverVersion'],
      'version': prefs.getInt('version') ?? account['version'],
      'userTimezone':
          prefs.getString('userTimezone') ?? account['userTimezone'],
      'allowedCompanyIds':
          prefs.getStringList('allowed_company_ids') ??
          account['allowedCompanyIds'],
    });
  }

  static Future<void> _restorePref(
    SharedPreferences prefs,
    String key,
    Object value,
  ) async {
    if (value is bool) {
      await prefs.setBool(key, value);
    } else if (value is int) {
      await prefs.setInt(key, value);
    } else if (value is double) {
      await prefs.setDouble(key, value);
    } else if (value is String) {
      await prefs.setString(key, value);
    } else if (value is List) {
      await prefs.setStringList(key, value.map((e) => e.toString()).toList());
    }
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value);
    if (value is double) return value.toInt();
    return null;
  }

  static List<int> _asIntList(dynamic value) {
    if (value is! List) return const [];
    return value
        .map((e) => e is int ? e : int.tryParse(e.toString()) ?? 0)
        .where((e) => e > 0)
        .toList();
  }

  /// `"18.0+e"` → `18`.
  static int? _majorVersion(String? serverVersion) {
    if (serverVersion == null || serverVersion.isEmpty) return null;
    final match = RegExp(r'^\d+').firstMatch(serverVersion);
    return match == null ? null : int.tryParse(match.group(0)!);
  }
}
