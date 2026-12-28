import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/security/session_store.dart';
import '../models/session_model.dart';

/// Handles local persistence of session, login state, and multi-account data
/// using SharedPreferences. Session ids go to secure storage ([SessionStore]).
class StorageService {
  /// Saves authenticated session details locally.
  ///
  /// Stores user, company, and server metadata required for session restore.
  Future<void> saveSession(SessionModel session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('userName', session.userName ?? '');
    await prefs.setString('userLogin', session.userLogin ?? '');
    await prefs.setInt('userId', session.userId ?? 0);
    await SessionStore.saveCurrent(session.sessionId);
    await prefs.setString('serverVersion', session.serverVersion ?? '');
    await prefs.setString('userLang', session.userLang ?? '');
    await prefs.setInt('partnerId', session.partnerId ?? 0);
    await prefs.setString('userTimezone', session.userTimezone ?? '');
    await prefs.setInt('companyId', session.companyId ?? 1);
    await prefs.setString('company_name', session.companyName ?? '');
    await prefs.setBool('isSystem', session.isSystem);
    await prefs.setInt('version', session.version ?? 0);

    /// Persisted so `getCurrentSession` can rebuild the company context: this
    /// list is injected as `allowed_company_ids` on every RPC, and leaving a
    /// previous account's value in place scopes the new user's records to
    /// companies they may not even belong to.
    if (session.allowedCompanyIds.isEmpty) {
      await prefs.remove('allowed_company_ids');
    } else {
      await prefs.setStringList(
        'allowed_company_ids',
        session.allowedCompanyIds.map((e) => e.toString()).toList(),
      );
    }
  }

  /// Saves login state and server connection details.
  ///
  /// Parameters:
  /// • isLoggedIn → Current login status
  /// • database → Active database name
  /// • url → Server base URL
  Future<void> saveLoginState({
    required bool isLoggedIn,
    required String database,
    required String url,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isLoggedIn', isLoggedIn);
    await prefs.setString('database', database);
    await prefs.setString('url', url);
  }

  /// Retrieves stored login status and connection configuration.
  ///
  /// Returns:
  /// Map containing login flag, local auth flag, database and URL.
  Future<Map<String, dynamic>> getLoginStatus() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'isLoggedIn': prefs.getBool('isLoggedIn') ?? false,
      // The App Lock switch in Settings writes `biometricEnabled`. This used to
      // read a separate `useLocalAuth` key that nothing ever set, so turning
      // the lock on never locked the app.
      'useLocalAuth': prefs.getBool('biometricEnabled') ?? false,
      'database': prefs.getString('database') ?? '',
      'url': prefs.getString('url') ?? '',
    };
  }

  static const _accountsKey = 'loggedInAccounts';

  /// Writes the account list, with the session ids kept apart in
  /// [SessionStore].
  Future<void> _writeAccounts(List<Map<String, dynamic>> accounts) async {
    final entries = <Map<String, dynamic>>[];
    for (final account in accounts) {
      final sessionId = (account['sessionId'] ?? '').toString();
      if (sessionId.isNotEmpty) {
        await SessionStore.saveForAccount(
          url: (account['url'] ?? '').toString(),
          database: (account['database'] ?? '').toString(),
          userLogin: (account['userLogin'] ?? '').toString(),
          sessionId: sessionId,
        );
      }
      entries.add({...account}..remove('sessionId'));
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_accountsKey, jsonEncode(entries));
  }

  /// Forgets the session ids of [accounts].
  Future<void> _clearSessions(Iterable<Map<String, dynamic>> accounts) async {
    for (final account in accounts) {
      await SessionStore.clearForAccount(
        url: (account['url'] ?? '').toString(),
        database: (account['database'] ?? '').toString(),
        userLogin: (account['userLogin'] ?? '').toString(),
      );
    }
  }

  /// Saves or updates logged-in account information.
  ///
  /// Ensures uniqueness using server URL, database and user login.
  Future<void> saveAccount(Map<String, dynamic> account) async {
    final accounts = await getAccounts();
    accounts.removeWhere(
      (a) =>
          a['userLogin'] == account['userLogin'] &&
          a['url'] == account['url'] &&
          a['database'] == account['database'],
    );

    accounts.add(account);

    await _writeAccounts(accounts);
  }

  /// Retrieves all stored logged-in accounts.
  ///
  /// Returns:
  /// List of stored account maps, each with its `sessionId`. An id an older
  /// version left in the list itself is moved to [SessionStore].
  Future<List<Map<String, dynamic>>> getAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    final accountsJson = prefs.getString(_accountsKey);
    if (accountsJson == null) return [];
    final decoded = jsonDecode(accountsJson) as List<dynamic>;
    final accounts = decoded.cast<Map<String, dynamic>>().toList();

    var hasPlainSession = false;
    for (final account in accounts) {
      if ((account['sessionId'] ?? '').toString().isNotEmpty) {
        hasPlainSession = true;
        continue;
      }
      account['sessionId'] = await SessionStore.ofAccount(
        url: (account['url'] ?? '').toString(),
        database: (account['database'] ?? '').toString(),
        userLogin: (account['userLogin'] ?? '').toString(),
      );
    }
    if (hasPlainSession) {
      try {
        await _writeAccounts(accounts);
      } on PlatformException {
        // Secure storage is unavailable; moved on a later read.
      }
    }
    return accounts;
  }

  /// Replaces the stored session id of one saved account, keeping its position
  /// in the list.
  ///
  /// Odoo 19+ rotates the session id of a live session every three hours
  /// (`SESSION_ROTATION_INTERVAL`) and drops the old id two minutes later, so
  /// the copy kept here would otherwise go stale while the account is in use.
  Future<void> updateAccountSessionId({
    required String url,
    required String database,
    required String userLogin,
    required String sessionId,
  }) async {
    final accounts = await getAccounts();

    var changed = false;
    for (final a in accounts) {
      if (a['url'] == url &&
          a['database'] == database &&
          a['userLogin'] == userLogin &&
          a['sessionId'] != sessionId) {
        a['sessionId'] = sessionId;
        changed = true;
      }
    }

    if (changed) await _writeAccounts(accounts);
  }

  /// Stores [image] on the saved account that is signed in right now, keeping
  /// its position in the list.
  ///
  /// The account is identified by server URL, database and login — what
  /// [saveAccount] dedupes on. `userId` is not enough: every Odoo database
  /// numbers its users from the same small integers (the admin is 2 almost
  /// everywhere), so matching on it wrote this user's photo onto another
  /// server's account and the switcher showed one picture for all of them.
  Future<void> updateCurrentAccountImage(String image) async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString('url') ?? '';
    final database = prefs.getString('database') ?? '';
    final userLogin = prefs.getString('userLogin') ?? '';
    if (url.isEmpty || database.isEmpty || userLogin.isEmpty) return;

    final accounts = await getAccounts();
    var changed = false;
    for (final a in accounts) {
      if (a['url'] == url &&
          a['database'] == database &&
          a['userLogin'] == userLogin &&
          a['image'] != image) {
        a['image'] = image;
        changed = true;
      }
    }

    if (changed) await _writeAccounts(accounts);
  }

  /// Clears all stored logged-in account entries.
  Future<void> clearAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    await _clearSessions(await getAccounts());
    await prefs.remove(_accountsKey);
  }

  /// Removes a stored account identified the way [saveAccount] dedupes them:
  /// server URL, database and login.
  Future<void> removeAccountByIdentity({
    required String url,
    required String database,
    required String userLogin,
  }) async {
    final accounts = await getAccounts();

    accounts.removeWhere(
      (a) =>
          a['url'] == url &&
          a['database'] == database &&
          a['userLogin'] == userLogin,
    );

    await _writeAccounts(accounts);
    await SessionStore.clearForAccount(
      url: url,
      database: database,
      userLogin: userLogin,
    );
  }
}
