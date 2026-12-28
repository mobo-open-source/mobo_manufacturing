import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../LoginPage/models/session_model.dart';
import '../../../LoginPage/services/auth_service.dart';
import '../../../LoginPage/services/odoo_server_database.dart';
import '../../../LoginPage/services/storage_service.dart';
import '../../../shared/utils/database_expiry.dart';
import '../../network/odoo_user_agent_client.dart';
import '../../security/secure_storage_service.dart';
import '../../security/session_store.dart';
import '../../session/user_scoped_cache.dart';
import '../services/connectivity_service.dart';

/// The server no longer accepts the active session: it was logged out in
/// Odoo (Preferences → Devices), the password changed, or `db_name` moved the
/// server to another database. A [OdooSessionExpiredException], so every
/// screen that already handles an expired session handles this one too.
class SessionEndedException extends OdooSessionExpiredException {
  SessionEndedException() : super(userMessage);

  /// What the user is told.
  static const String userMessage =
      'Your session has expired. Please sign in again.';

  @override
  String toString() => userMessage;
}

/// Central manager for Odoo session lifecycle and RPC safety handling.
///
/// Handles:
/// - Login & session persistence
/// - Session caching & refresh
/// - Odoo client lifecycle
/// - Company context injection
/// - Safe RPC calls that sign out once the server ends the session
class CompanySessionManager {
  static OdooClient? _client;
  static SessionModel? _cachedSession;

  /// Identity the cached [_client] was built for, as
  /// `url|database|sessionId|userId`.
  ///
  /// Compared against local storage on every use so a client can never outlive
  /// the account that created it, no matter which code path repointed the
  /// stored session.
  static String? _clientFingerprint;

  static int _identityGeneration = 0;

  /// Bumped whenever the active account changes.
  ///
  /// Long running fetches capture this before their first await and discard
  /// their result if it has moved, so a slow response for the previous account
  /// cannot land on the new account's screen.
  static int get identityGeneration => _identityGeneration;

  /// Prevents parallel refresh calls.
  static bool _isRefreshing = false;

  /// Last successful authentication time.
  static DateTime? _lastAuthTime;

  /// Duration for which cached client/session is considered valid.
  static const Duration _sessionCacheValidDuration = Duration(minutes: 5);

  /// Optional listener for session updates (UI refresh / state sync).
  static Function(SessionModel)? _onSessionUpdated;

  /// Register listener to be notified when session changes.
  static void registerSessionListener(Function(SessionModel) callback) {
    _onSessionUpdated = callback;
  }

  /// Detects whether an error is authentication/session related.
  static bool _isAuthError(Object e) {
    final errorStr = e.toString().toLowerCase();
    return errorStr.contains('401') ||
        errorStr.contains('unauthorized') ||
        errorStr.contains('access denied') ||
        errorStr.contains('invalid session') ||
        errorStr.contains('session expired') ||
        errorStr.contains('authentication') ||
        errorStr.contains('forbidden') ||
        errorStr.contains('403');
  }

  /// Forces reload of session from SharedPreferences.
  static Future<void> forceRefreshFromPrefs() async {
    _cachedSession = null;
    await getCurrentSession();
  }

  /// Returns the active session, loading it from local storage whenever the
  /// cached copy is missing or belongs to a different account.
  ///
  /// The identity comparison is what stops a stale cache from outliving an
  /// account switch: any path that repoints the stored session — switching
  /// accounts, a 2FA login overwriting the session cookie — is picked up here
  /// even if it forgot to call [clearSessionCache].
  static Future<SessionModel?> getCurrentSession() async {
    final prefs = await SharedPreferences.getInstance();
    final isLoggedIn = prefs.getBool('isLoggedIn') ?? false;
    if (!isLoggedIn) return null;

    final String sessionId = await SessionStore.current();
    final int? userId = prefs.getInt('userId');
    final String? url = prefs.getString('url');

    if (sessionId.isEmpty || userId == null || url == null || url.isEmpty) {
      return null;
    }

    /// Only the identity is compared: company selection is updated in memory
    /// alongside disk, and comparing it too would throw away a company switch.
    final cached = _cachedSession;
    if (cached != null &&
        cached.sessionId == sessionId &&
        cached.userId == userId) {
      return cached;
    }

    /// Convert stored allowed company ids (string list) to int list.
    final List<String> allowedRaw =
        prefs.getStringList('allowed_company_ids') ?? [];
    final List<int> allowedCompanyIds = allowedRaw
        .map((e) => int.tryParse(e) ?? 0)
        .where((e) => e > 0)
        .toList();

    final session = SessionModel(
      sessionId: sessionId,
      userName: prefs.getString('userName'),
      userLogin: prefs.getString('userLogin'),
      userId: userId,
      serverVersion: prefs.getString('serverVersion'),
      userLang: prefs.getString('userLang'),
      partnerId: prefs.getInt('partnerId'),
      userTimezone: prefs.getString('userTimezone'),
      companyId: prefs.getInt('companyId'),
      companyName: prefs.getString('company_name'),
      isSystem: prefs.getBool('isSystem') ?? false,
      version: prefs.getInt('version'),
      allowedCompanyIds: allowedCompanyIds,
    );

    _cachedSession = session;

    /// Update connectivity monitoring with current server.
    ConnectivityService.instance.setCurrentServerUrl(url);
    return session;
  }

  /// Returns whether login state exists locally.
  static Future<bool> isSessionValid() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('isLoggedIn') ?? false;
  }

  /// Notifies listeners after session creation/update.
  static Future<void> notifySessionCreated() async {
    await forceRefreshFromPrefs();
    final session = await getCurrentSession();
    if (session != null) {
      _onSessionUpdated?.call(session);
    }
  }

  /// Initializes session from browser session cookie.
  ///
  /// [sessionInfo] is Odoo's `session_info`: the login is under `username`
  /// (there is no `login` key in any version) and the company only under
  /// `user_companies.current_company`, so both are resolved here.
  static Future<void> loginFromBrowserSession({
    required String sessionId,
    required String url,
    required String database,
    required Map<String, dynamic> sessionInfo,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    final String userLogin =
        (sessionInfo['username'] ?? sessionInfo['login'] ?? '').toString();
    final company = _currentCompanyOf(sessionInfo);
    final String serverVersion =
        (sessionInfo['server_version'] ??
                (sessionInfo['server_version_info'] as List?)?.first ??
                '')
            .toString();
    final int majorVersion = AuthService().parseMajorVersion(serverVersion);

    /// Persist session basics.
    await prefs.setBool('isLoggedIn', true);
    await prefs.setString('url', url);
    await prefs.setString('database', database);
    await SessionStore.saveCurrent(sessionId);

    /// Persist user/session metadata.
    await prefs.setInt('userId', sessionInfo['uid']);
    await prefs.setString('userName', sessionInfo['name']);
    await prefs.setString('userLogin', userLogin);
    await prefs.setString('serverVersion', serverVersion);
    await prefs.setInt('version', majorVersion);
    await prefs.setString(
      'userLang',
      sessionInfo['user_context']['lang'] ?? 'en_US',
    );
    await prefs.setString(
      'userTimezone',
      sessionInfo['user_context']['tz'] ?? 'UTC',
    );
    await prefs.setInt('partnerId', sessionInfo['partner_id']);
    await prefs.setInt('companyId', company.id);
    await prefs.setString('company_name', company.name);
    await prefs.setBool('isSystem', sessionInfo['is_system'] ?? false);

    /// Build Odoo session object.
    final odooSession = OdooSession(
      id: sessionId,
      dbName: database,
      userId: sessionInfo['uid'],
      partnerId: sessionInfo['partner_id'],
      userLogin: userLogin,
      userName: sessionInfo['name'],
      userLang: sessionInfo['user_context']['lang'] ?? 'en_US',
      userTz: sessionInfo['user_context']['tz'] ?? 'UTC',
      isSystem: sessionInfo['is_system'] ?? false,
      serverVersion: serverVersion,
      companyId: company.id,
      allowedCompanies: [],
    );

    /// Reset old client before creating new one.
    _client?.close();
    _client = OdooClient(
      url,
      sessionId: odooSession,
      httpClient: OdooUserAgentClient(),
    );
    _clientFingerprint = await _storedIdentity();

    /// Cache session locally.
    _cachedSession = SessionModel(
      sessionId: sessionId,
      userId: sessionInfo['uid'],
      userName: sessionInfo['name'],
      userLogin: userLogin,
      serverVersion: odooSession.serverVersion,
      userLang: odooSession.userLang,
      partnerId: odooSession.partnerId,
      userTimezone: odooSession.userTz,
      companyId: odooSession.companyId,
      companyName: company.name,
      isSystem: odooSession.isSystem,
      version: majorVersion,
    );

    _lastAuthTime = DateTime.now();
    _onSessionUpdated?.call(_cachedSession!);
  }

  /// Current company of a `session_info` payload.
  ///
  /// `user_companies.current_company` is a plain id since Odoo 15 (a
  /// `[id, name]` pair in 13/14) and is the only place any version carries the
  /// company — the top-level `company_id` / `company_name` keys never existed.
  static ({int id, String name}) _currentCompanyOf(
    Map<String, dynamic> sessionInfo,
  ) {
    final companies = sessionInfo['user_companies'];
    if (companies is Map) {
      final current = companies['current_company'];
      final int? id = current is List ? current.first as int? : current as int?;
      if (id != null) {
        final allowed = companies['allowed_companies'];
        final entry = allowed is Map ? allowed['$id'] : null;
        final name = entry is Map
            ? entry['name']
            : (current is List && current.length > 1 ? current[1] : null);
        return (id: id, name: (name ?? '').toString());
      }
    }
    return (
      id: (sessionInfo['company_id'] as int?) ?? 1,
      name: (sessionInfo['company_name'] ?? '').toString(),
    );
  }

  /// Authenticates user and creates new session.
  static Future<bool> loginAndSaveSession({
    required String serverUrl,
    required String database,
    required String userLogin,
    required String password,
    existingSessionId,
    bool autoLoadCompanies = true,
  }) async {
    /// Ensure URL contains protocol.
    String normalizedUrl = serverUrl.trim();
    if (!normalizedUrl.startsWith('http://') &&
        !normalizedUrl.startsWith('https://')) {
      normalizedUrl = 'https://$normalizedUrl';
    }

    try {
      /// Validate connectivity before login attempt.
      await ConnectivityService.instance.ensureInternetOrThrow();
      await ConnectivityService.instance.ensureServerReachable(normalizedUrl);
    } catch (e) {
      rethrow;
    }

    final authService = AuthService();
    final SessionModel? sessionModel = await authService.authenticateOdoo(
      url: normalizedUrl,
      database: database,
      username: userLogin,
      password: password,
      sessionId: existingSessionId,
    );

    if (sessionModel == null) return false;

    /// Signing in as somebody else must not inherit the previous account's
    /// company selection, cached profile, running timers or offline master
    /// data. Doing it here covers every login path — password, 2FA and
    /// "add account" — while a plain session refresh for the same user keeps
    /// its still valid caches.
    final identityChanged = await UserScopedCache.clearIfIdentityChanged(
      url: normalizedUrl,
      database: database,
      userLogin: userLogin,
    );

    /// The same account signing in again — a refresh, or the company switch
    /// that asks for one — keeps the companies it chose to read from: the
    /// server only reports all of them, and saving that would widen every
    /// request until the company selector is next opened.
    final signedIn = identityChanged
        ? sessionModel
        : await _keepingChosenCompanies(sessionModel);

    /// Persist session & login state.
    final storage = StorageService();
    await storage.saveSession(signedIn);
    await storage.saveLoginState(
      isLoggedIn: true,
      database: database,
      url: normalizedUrl,
    );

    /// Recreate Odoo client using stored values.
    final prefs = await SharedPreferences.getInstance();
    final db = prefs.getString('database') ?? '';
    final sessionId = await SessionStore.current();
    final serverVersion = prefs.getString('serverVersion') ?? '';
    final userLang = prefs.getString('userLang') ?? '';
    final allowedCompaniesStringList =
        prefs.getStringList('allowedCompanies') ?? [];

    final allowedCompanies = allowedCompaniesStringList
        .map((jsonString) => Company.fromJson(jsonDecode(jsonString)))
        .toList();
    final session = OdooSession(
      id: sessionId,
      userId: prefs.getInt('userId') ?? 0,
      partnerId: prefs.getInt('partnerId') ?? 0,
      userLogin: prefs.getString('userLogin') ?? '',
      userName: prefs.getString('userName') ?? '',
      userLang: userLang,
      userTz: '',
      isSystem: prefs.getBool('isSystem') ?? false,
      dbName: db,
      serverVersion: serverVersion,
      companyId: prefs.getInt('companyId') ?? 1,
      allowedCompanies: allowedCompanies,
    );
    _client?.close();
    _client = null;

    _client = OdooClient(
      normalizedUrl,
      sessionId: session,
      httpClient: OdooUserAgentClient(),
    );
    _clientFingerprint = await _storedIdentity();
    _cachedSession = signedIn;
    _lastAuthTime = DateTime.now();
    if (identityChanged) _identityGeneration++;

    ConnectivityService.instance.setCurrentServerUrl(normalizedUrl);
    _onSessionUpdated?.call(signedIn);

    /// Kept in platform secure storage so [refreshSession] can re-authenticate
    /// without bouncing the user to the login screen. It is also what makes
    /// switching back to a saved account work after Odoo has expired its
    /// session. Stored under the login Odoo reported rather than the one that
    /// was typed, so the key matches what [refreshSession] looks up.
    await SecureStorageService().savePassword(
      url: normalizedUrl,
      database: database,
      username: (sessionModel.userLogin?.isNotEmpty ?? false)
          ? sessionModel.userLogin!
          : userLogin,
      password: password,
    );
    await OdooServerDatabase.rememberDatabase(normalizedUrl, database);

    return true;
  }

  /// [session] reading from the companies the user ticked in the company
  /// selector (`selected_allowed_company_ids`), when they ticked any that are
  /// theirs; as it is otherwise.
  static Future<SessionModel> _keepingChosenCompanies(
    SessionModel session,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final chosen = chosenCompanies(
      userCompanies: session.allowedCompanyIds,
      stored: prefs.getStringList('selected_allowed_company_ids') ?? const [],
    );
    if (chosen.isEmpty) return session;

    return SessionModel(
      sessionId: session.sessionId,
      userName: session.userName,
      userLogin: session.userLogin,
      userId: session.userId,
      serverVersion: session.serverVersion,
      userLang: session.userLang,
      partnerId: session.partnerId,
      userTimezone: session.userTimezone,
      companyId: session.companyId,
      companyName: session.companyName,
      isSystem: session.isSystem,
      version: session.version,
      allowedCompanyIds: chosen,
    );
  }

  /// The ids in [stored] (as the preferences hold them) that are among
  /// [userCompanies], in the order they were stored.
  @visibleForTesting
  static List<int> chosenCompanies({
    required List<int> userCompanies,
    required List<String> stored,
  }) => [
    for (final raw in stored)
      if (int.tryParse(raw) case final id? when userCompanies.contains(id)) id,
  ];

  /// Clears cached session and client instance.
  ///
  /// Also bumps [identityGeneration], so any request already in flight for the
  /// outgoing account is ignored when it comes back.
  static Future<void> clearSessionCache() async {
    _cachedSession = null;
    _client?.close();
    _client = null;
    _clientFingerprint = null;
    _lastAuthTime = null;
    _isRefreshing = false;
    _identityGeneration++;
  }

  /// Identity of the account currently persisted in local storage.
  static Future<String> _storedIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    return [
      prefs.getString('url') ?? '',
      prefs.getString('database') ?? '',
      await SessionStore.current(),
      prefs.getInt('userId') ?? 0,
    ].join('|');
  }

  /// Restores session for selected company context.
  static Future<bool> restoreSession({required int companyId}) async {
    if (companyId <= 0) return false;

    final session = await getCurrentSession();
    if (session == null) return false;

    final url = (await SharedPreferences.getInstance()).getString('url') ?? '';
    if (url.isEmpty) return false;

    try {
      await ConnectivityService.instance.ensureInternetOrThrow();
      await ConnectivityService.instance.ensureServerReachable(url);

      /// Update session with new company selection. The allowed companies are
      /// carried over: dropping them here would clear the persisted
      /// `allowed_company_ids` that every request is scoped by.
      final updatedSession = SessionModel(
        sessionId: session.sessionId,
        userName: session.userName,
        userLogin: session.userLogin,
        userId: session.userId,
        serverVersion: session.serverVersion,
        userLang: session.userLang,
        partnerId: session.partnerId,
        userTimezone: session.userTimezone,
        companyId: companyId,
        companyName: session.companyName,
        isSystem: session.isSystem,
        version: session.version,
        allowedCompanyIds: session.allowedCompanyIds,
      );

      final prefs = await SharedPreferences.getInstance();
      final db = prefs.getString('database') ?? '';
      final sessionId = await SessionStore.current();
      final serverVersion = prefs.getString('serverVersion') ?? '';
      final userLang = prefs.getString('userLang') ?? '';
      final allowedCompaniesStringList =
          prefs.getStringList('allowedCompanies') ?? [];

      final allowedCompanies = allowedCompaniesStringList
          .map((jsonString) => Company.fromJson(jsonDecode(jsonString)))
          .toList();
      final odooSession = OdooSession(
        id: sessionId,
        userId: prefs.getInt('userId') ?? 0,
        partnerId: prefs.getInt('partnerId') ?? 0,
        userLogin: prefs.getString('userLogin') ?? '',
        userName: prefs.getString('userName') ?? '',
        userLang: userLang,
        userTz: '',
        isSystem: prefs.getBool('isSystem') ?? false,
        dbName: db,
        serverVersion: serverVersion,
        companyId: prefs.getInt('companyId') ?? 1,
        allowedCompanies: allowedCompanies,
      );

      final OdooClient client = OdooClient(
        url,
        sessionId: odooSession,
        httpClient: OdooUserAgentClient(),
      );
      await StorageService().saveSession(updatedSession);

      _client = client;
      _clientFingerprint = await _storedIdentity();
      _cachedSession = updatedSession;
      _lastAuthTime = DateTime.now();
      ConnectivityService.instance.setCurrentServerUrl(url);
      _onSessionUpdated?.call(updatedSession);

      return true;
    } catch (e) {
      return false;
    }
  }

  static Future<void> updateCompanySelection({
    required int companyId,
    required List<int> allowedCompanyIds,
  }) async {
    final session = await getCurrentSession();
    if (session == null) return;

    final updated = SessionModel(
      sessionId: session.sessionId,
      userName: session.userName,
      userLogin: session.userLogin,
      userId: session.userId,
      serverVersion: session.serverVersion,
      userLang: session.userLang,
      partnerId: session.partnerId,
      userTimezone: session.userTimezone,
      companyId: companyId,
      companyName: session.companyName,
      isSystem: session.isSystem,
      version: session.version,
      allowedCompanyIds: allowedCompanyIds,
    );

    await StorageService().saveSession(updated);
    _cachedSession = updated;
    _onSessionUpdated?.call(updated);
  }

  static Future<List<Map<String, dynamic>>> getAllowedCompaniesList() async {
    final client = await getClientEnsured();
    final session = await getCurrentSession();
    if (session == null || session.userId == null) return [];

    try {
      final result = await client.callKw({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [session.userId],
          ['company_ids'],
        ],
        'kwargs': {},
      });

      if (result is List && result.isNotEmpty) {
        final companyIds =
            (result[0]['company_ids'] as List?)?.cast<int>() ?? [];
        if (companyIds.isEmpty) return [];

        final companies = await client.callKw({
          'model': 'res.company',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', companyIds],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'name'],
          },
        });

        if (companies is List) {
          return companies.cast<Map<String, dynamic>>();
        }
      }
    } catch (_) {
      // The selector shows no companies, as for a user who has none.
    }

    return [];
  }

  static Future<int?> getSelectedCompanyId() async {
    final session = await getCurrentSession();
    if (session?.companyId != null) {
      return session!.companyId;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt('selected_company_id');
    } catch (_) {
      return null;
    }
  }

  static Future<List<int>> getSelectedAllowedCompanyIds() async {
    final session = await getCurrentSession();
    if (session != null && session.allowedCompanyIds.isNotEmpty) {
      return session.allowedCompanyIds;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('selected_allowed_company_ids') ?? [];
      return raw.map((e) => int.tryParse(e) ?? -1).where((e) => e > 0).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<dynamic> callKwWithCompany(
    Map<String, dynamic> payload, {
    int? companyId,
    List<int>? allowedCompanyIds,
  }) async {
    final map = Map<String, dynamic>.from(payload);

    Map<String, dynamic> kwargs = {};
    final rawKwargs = map['kwargs'];
    if (rawKwargs is Map) {
      kwargs = rawKwargs.map((key, value) => MapEntry(key.toString(), value));
    }

    Map<String, dynamic> ctx = {};
    final rawCtx = kwargs['context'];
    if (rawCtx is Map) {
      ctx = rawCtx.map((key, value) => MapEntry(key.toString(), value));
    }
    int? selectedCompany = companyId;
    List<int>? allowed = allowedCompanyIds;

    if (selectedCompany == null || allowed == null) {
      final session = await getCurrentSession();
      selectedCompany ??= session?.companyId ?? await getSelectedCompanyId();
      allowed ??= session?.allowedCompanyIds.isNotEmpty == true
          ? session!.allowedCompanyIds
          : await getSelectedAllowedCompanyIds();
    }

    if (selectedCompany != null) {
      ctx['company_id'] = selectedCompany;

      /// Odoo's `env.company` resolves to `allowed_company_ids[0]` — NOT
      /// `context['company_id']` — so the selected company must be placed
      /// first, or company-scoped checks (e.g. hr.employee lookups) will
      /// silently run against whichever company happened to be first.
      final rest = <int>{...allowed}..remove(selectedCompany);
      ctx['allowed_company_ids'] = <int>[selectedCompany, ...rest];
    }

    kwargs['context'] = ctx;
    map['kwargs'] = kwargs;

    return callWithSession((client) => client.callKw(map));
  }

  static Future<dynamic> callSystrayAttendance({
    required double latitude,
    required double longitude,
  }) async {
    return callWithSession((client) async {
      return await client.callRPC(
        '/hr_attendance/systray_check_in_out',
        'call',
        {'latitude': latitude, 'longitude': longitude},
      );
    });
  }

  /// Refreshes session using stored credentials from secure storage.
  static Future<bool> refreshSession() async {
    if (_isRefreshing) {
      await Future.delayed(const Duration(milliseconds: 500));
      return await isSessionValid();
    }
    _isRefreshing = true;
    try {
      final current = await getCurrentSession();
      if (current == null) return false;

      final prefs = await SharedPreferences.getInstance();
      final database = prefs.getString('database') ?? '';
      final url = prefs.getString('url') ?? '';
      final userLogin = current.userLogin ?? '';

      final secureStorage = SecureStorageService();
      final password = await secureStorage.getPassword(
        url: url,
        database: database,
        username: userLogin,
      );

      if (password == null || password.isEmpty) {
        return false;
      }

      if (password.isEmpty) return false;

      try {
        return await loginAndSaveSession(
          serverUrl: url,
          database: database,
          userLogin: userLogin,
          password: password,
        );
      } on Exception catch (e) {
        // A second-factor account cannot be re-authenticated from the saved
        // password alone; report "not refreshed" instead of failing the caller.
        if (isTwoFactorRequiredError(e)) return false;
        rethrow;
      }
    } finally {
      _isRefreshing = false;
    }
  }

  static Future<void> initializeFromBrowserSession() async {
    final prefs = await SharedPreferences.getInstance();

    final String? rawSessionId = prefs.getString('odoo_session_id_raw');
    final String? url = prefs.getString('url');
    final String? database = prefs.getString('database');

    if (rawSessionId == null || rawSessionId.isEmpty) {
      return;
    }
    if (url == null || url.isEmpty) {
      return;
    }
    if (database == null || database.isEmpty) {
      return;
    }

    String cleanSessionId = rawSessionId.trim();
    if (cleanSessionId.contains(';')) {
      cleanSessionId = cleanSessionId.split(';').first.trim();
    }
    if (cleanSessionId.contains('=')) {
      cleanSessionId = cleanSessionId.split('=').last.trim();
    }

    final odooSession = OdooSession(
      id: cleanSessionId,
      dbName: database,
      userId: prefs.getInt('userId') ?? 0,
      partnerId: prefs.getInt('partnerId') ?? 0,
      userLogin: prefs.getString('userLogin') ?? '',
      userName: prefs.getString('userName') ?? '',
      userLang: prefs.getString('userLang') ?? 'en_US',
      userTz: prefs.getString('userTimezone') ?? 'UTC',
      isSystem: prefs.getBool('isSystem') ?? false,
      serverVersion: prefs.getString('serverVersion') ?? '',
      companyId: prefs.getInt('companyId') ?? 1,
      allowedCompanies: [],
    );

    _client?.close();
    _client = null;

    try {
      _client = OdooClient(
        url,
        sessionId: odooSession,
        httpClient: OdooUserAgentClient(),
      );
      _clientFingerprint = await _storedIdentity();

      _cachedSession = SessionModel(
        sessionId: cleanSessionId,
        userId: odooSession.userId,
        userName: odooSession.userName,
        userLogin: odooSession.userLogin,
        serverVersion: odooSession.serverVersion,
        userLang: odooSession.userLang,
        partnerId: odooSession.partnerId,
        userTimezone: odooSession.userTz,
        companyId: odooSession.companyId,
        companyName: prefs.getString('company_name') ?? 'Company',
        isSystem: odooSession.isSystem,
      );

      _lastAuthTime = DateTime.now();

      ConnectivityService.instance.setCurrentServerUrl(url);
      _onSessionUpdated?.call(_cachedSession!);
    } catch (e) {
      _client = null;
      _clientFingerprint = null;
      _cachedSession = null;
    }
  }

  /// Ensures valid Odoo client instance exists.
  static Future<OdooClient> getClientEnsured() async {
    final session = await getCurrentSession();
    if (session == null) throw StateError('No session. Login required.');

    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString('url') ?? '';
    if (prefs.containsKey('odoo_session_id_raw')) {
      await initializeFromBrowserSession();
      if (_client != null) return _client!;
    }

    final identity = await _storedIdentity();

    /// A cached client carries the cookie of whoever it was built for. If the
    /// stored identity has moved on — account switch, re-login, refreshed
    /// session — reusing it would send the *previous* user's credentials, so
    /// drop it before the reuse check below.
    if (_clientFingerprint != null && _clientFingerprint != identity) {
      _client?.close();
      _client = null;
      _clientFingerprint = null;
      _lastAuthTime = null;
    }

    /// Reuse cached client if still valid.
    if (_client != null &&
        _cachedSession != null &&
        _lastAuthTime != null &&
        DateTime.now().difference(_lastAuthTime!) <
            _sessionCacheValidDuration) {
      return _client!;
    }

    try {
      await ConnectivityService.instance.ensureInternetOrThrow();
      await ConnectivityService.instance.ensureServerReachable(url);

      final prefs = await SharedPreferences.getInstance();
      final db = prefs.getString('database') ?? '';
      final sessionId = await SessionStore.current();
      final serverVersion = prefs.getString('serverVersion') ?? '';
      final userLang = prefs.getString('userLang') ?? '';
      final allowedCompaniesStringList =
          prefs.getStringList('allowedCompanies') ?? [];

      final allowedCompanies = allowedCompaniesStringList
          .map((jsonString) => Company.fromJson(jsonDecode(jsonString)))
          .toList();
      final session = OdooSession(
        id: sessionId,
        userId: prefs.getInt('userId') ?? 0,
        partnerId: prefs.getInt('partnerId') ?? 0,
        userLogin: prefs.getString('userLogin') ?? '',
        userName: prefs.getString('userName') ?? '',
        userLang: userLang,
        userTz: '',
        isSystem: prefs.getBool('isSystem') ?? false,
        dbName: db,
        serverVersion: serverVersion,
        companyId: prefs.getInt('companyId') ?? 1,
        allowedCompanies: allowedCompanies,
      );

      final client = OdooClient(
        url,
        sessionId: session,
        httpClient: OdooUserAgentClient(),
      );

      _client = client;
      _clientFingerprint = identity;
      _lastAuthTime = DateTime.now();
      return client;
    } on NoInternetException {
      return _unauthenticatedClient(url);
    } on ServerUnreachableException {
      return _unauthenticatedClient(url);
    }
  }

  /// Client used while the server is unreachable.
  ///
  /// It carries no session, so it must never be mistaken for a live one: the
  /// fingerprint and auth time are cleared so the next call rebuilds an
  /// authenticated client instead of reusing this one.
  static OdooClient _unauthenticatedClient(String url) {
    final client = OdooClient(url, httpClient: OdooUserAgentClient());
    _client = client;
    _clientFingerprint = null;
    _lastAuthTime = null;
    return client;
  }

  /// Runs [action] with the active session.
  ///
  /// A failure that looks like a dead session is settled by asking the server
  /// ([_sessionStillValid]) rather than by signing in again with the saved
  /// password. A session the user or the server ended (Odoo's Preferences →
  /// Devices → Log out, a password change, `db_name` moving to another
  /// database) has to stay ended, as it does in the browser:
  /// - the session is gone: the app signs out and opens login
  ///   ([onSessionEnded]), and the call throws [SessionEndedException];
  /// - the server cannot be reached: the error is thrown as it is, and the
  ///   user stays signed in;
  /// - the session holds: the call is retried once.
  static Future<T> callWithSession<T>(
    Future<T> Function(OdooClient client) action,
  ) async {
    final client = await getClientEnsured();
    // Read before the call: `odoo_rpc` clears the client's id itself when
    // Odoo answers that the session expired.
    final sessionId = client.sessionId?.id ?? '';
    try {
      final result = await action(client);
      await _persistRotatedSessionId(client);
      return result;
    } catch (e) {
      if (e is NoInternetException || e is ServerUnreachableException) rethrow;
      // Never retried: signing in again would only meet the same expired
      // database.
      if (e is DatabaseExpiredException) rethrow;
      if (!_mayBeEndedSession(e)) {
        // The response that failed may still have carried the rotated cookie.
        // Not so for a dead session: its cookie is a new, anonymous one.
        await _persistRotatedSessionId(client);
        rethrow;
      }
      // A client built while the server was unreachable carries no session,
      // so its failure says nothing about the user's session.
      if (sessionId.isEmpty) rethrow;
      if (!await _checkSessionOnce(sessionId)) {
        await _endSession();
        throw SessionEndedException();
      }
      if (!_hasSession(client) && identical(client, _client)) {
        // Still valid, but the client dropped its id: build it again.
        _client = null;
        _clientFingerprint = null;
        _lastAuthTime = null;
      }
      final retry = await getClientEnsured();
      final result = await action(retry);
      await _persistRotatedSessionId(retry);
      return result;
    }
  }

  /// Called once the server has ended the active session, to sign the user
  /// out and show the login screen. Registered by the app at start-up.
  static Future<void> Function()? onSessionEnded;

  /// Set while [withoutEndingSession] runs.
  static int _quietDepth = 0;

  /// Shared in-flight check, so concurrent failures ask the server once.
  static Future<bool>? _check;

  /// Shared in-flight sign-out, so concurrent failures sign out once.
  static Future<void>? _ending;

  /// Runs [body] without signing out when a session turns out to be ended:
  /// the call still throws [SessionEndedException], and [body] decides.
  ///
  /// For the account switcher, which tries a saved account's session and
  /// rolls back to the previous account when it is gone.
  static Future<T> withoutEndingSession<T>(Future<T> Function() body) async {
    _quietDepth++;
    try {
      return await body();
    } finally {
      _quietDepth--;
    }
  }

  /// Asks the server whether the active session still holds, and signs out
  /// if it does not.
  ///
  /// For moments with no call to fail, such as the app coming back to the
  /// foreground after the user logged the device out in Odoo. An unreachable
  /// server, or no one signed in, changes nothing.
  static Future<void> verifySession() async {
    try {
      if (await getCurrentSession() == null) return;
      final sessionId = await liveSessionId();
      if (sessionId.isEmpty) return;
      if (!await _checkSessionOnce(sessionId)) await _endSession();
    } catch (_) {
      // Unreachable is not ended; the next call will tell.
    }
  }

  /// Whether [e] is what Odoo answers a session it no longer has: its
  /// session-expired fault, or an HTML page where JSON was due (its login
  /// page, or a 404 once `db_name` has moved the server to another database).
  static bool _mayBeEndedSession(Object e) =>
      e is OdooSessionExpiredException ||
      e is FormatException ||
      _isAuthError(e);

  static bool _hasSession(OdooClient client) =>
      (client.sessionId?.id ?? '').isNotEmpty;

  static Future<bool> _checkSessionOnce(String sessionId) => _check ??=
      _sessionStillValid(sessionId).whenComplete(() => _check = null);

  /// Asks Odoo who [sessionId] belongs to.
  ///
  /// Throws when the server cannot be reached; any answer that is not the
  /// signed-in user's live session means the session is gone.
  static Future<bool> _sessionStillValid(String sessionId) async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString('url') ?? '';
    final client = OdooClient(
      url,
      sessionId: _bareSession(sessionId, prefs.getString('database') ?? ''),
      httpClient: OdooUserAgentClient(),
    );
    try {
      final info = await client.callRPC(
        '/web/session/get_session_info',
        'call',
        <String, dynamic>{},
      );
      final uid = info is Map ? info['uid'] : null;
      final userId = (await getCurrentSession())?.userId;
      return uid is int && uid > 0 && uid == userId;
    } on OdooException {
      return false;
    } on FormatException {
      return false;
    } finally {
      client.close();
    }
  }

  /// An [OdooSession] carrying only what a request needs: its id.
  static OdooSession _bareSession(String sessionId, String database) =>
      OdooSession(
        id: sessionId,
        userId: 0,
        partnerId: 0,
        userLogin: '',
        userName: '',
        userLang: '',
        userTz: '',
        isSystem: false,
        dbName: database,
        serverVersion: '',
        companyId: 0,
        allowedCompanies: const [],
      );

  static Future<void> _endSession() {
    if (_quietDepth > 0) return Future.value();
    return _ending ??= Future(() async {
      await onSessionEnded?.call();
    }).whenComplete(() => _ending = null);
  }

  /// Ends [sessionId] on the server at [url]. Best effort: the local sign-out
  /// is what signs the user out, so this never throws.
  static Future<void> endServerSession({
    required String url,
    required String database,
    required String sessionId,
  }) async {
    if (url.isEmpty || sessionId.isEmpty) return;
    final client = OdooClient(
      url,
      sessionId: _bareSession(sessionId, database),
      httpClient: OdooUserAgentClient(),
    );
    try {
      await client.destroySession().timeout(const Duration(seconds: 10));
    } catch (_) {
    } finally {
      client.close();
    }
  }

  /// The id the server accepts for the active session now: the live client's
  /// when it belongs to the stored account, else the stored one.
  static Future<String> liveSessionId() async {
    final stored = await SessionStore.current();
    final client = _client;
    if (client != null &&
        _clientFingerprint != null &&
        _clientFingerprint == await _storedIdentity()) {
      final live = client.sessionId?.id ?? '';
      if (live.isNotEmpty) return live;
    }
    return stored;
  }

  /// Stores the session id the server rotated to, so the next client built
  /// from local storage keeps a session Odoo still honours.
  ///
  /// Odoo 19 and 20 swap the `session_id` cookie of a logged-in session every
  /// three hours (`SESSION_ROTATION_INTERVAL`, `Session.rotate(soft=True)`),
  /// answering the first request after that with a new `Set-Cookie`, and stop
  /// accepting the old id two minutes later (`SESSION_DELETION_TIMER`). The
  /// [OdooClient] picks the new id up, but clients are rebuilt from the stored
  /// one every few minutes, so without this the stored id goes dead — silently
  /// recoverable for password accounts (a re-login), fatal for 2FA accounts,
  /// which cannot re-login without a code. Odoo 17 and 18 never rotate, so
  /// there the ids always match and this is a no-op.
  ///
  /// Never throws: the call that triggered it must not fail because of it.
  static Future<void> _persistRotatedSessionId(OdooClient client) async {
    try {
      final liveId = client.sessionId?.id ?? '';
      if (liveId.isEmpty || !identical(client, _client)) return;

      final prefs = await SharedPreferences.getInstance();
      final storedId = await SessionStore.current();
      if (storedId.isEmpty || storedId == liveId) return;

      /// The account may have been switched while the request was in flight;
      /// only the one this client was built for may have its id replaced.
      if (_clientFingerprint != await _storedIdentity()) return;

      await SessionStore.saveCurrent(liveId);
      await StorageService().updateAccountSessionId(
        url: prefs.getString('url') ?? '',
        database: prefs.getString('database') ?? '',
        userLogin: prefs.getString('userLogin') ?? '',
        sessionId: liveId,
      );
      _clientFingerprint = await _storedIdentity();

      final cached = _cachedSession;
      if (cached != null && cached.sessionId == storedId) {
        _cachedSession = SessionModel(
          sessionId: liveId,
          userName: cached.userName,
          userLogin: cached.userLogin,
          userId: cached.userId,
          serverVersion: cached.serverVersion,
          userLang: cached.userLang,
          partnerId: cached.partnerId,
          userTimezone: cached.userTimezone,
          companyId: cached.companyId,
          companyName: cached.companyName,
          isSystem: cached.isSystem,
          version: cached.version,
          allowedCompanyIds: cached.allowedCompanyIds,
        );
      }
    } catch (_) {
      // The stored id stays; a later call stores the rotated one.
    }
  }

  /// Safe wrapper for callKw with company context injection.
  static Future<dynamic> safeCallKw(Map<String, dynamic> payload) {
    return callKwWithCompany(payload);
  }

  /// Safe wrapper for callKw without company context.
  static Future<dynamic> safeCallKwWithoutCompany(
    Map<String, dynamic> payload,
  ) {
    return callWithSession((client) => client.callKw(payload));
  }
}
