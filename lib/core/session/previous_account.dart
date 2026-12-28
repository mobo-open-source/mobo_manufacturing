import 'package:shared_preferences/shared_preferences.dart';

import '../../LoginPage/models/session_model.dart';
import '../../LoginPage/services/storage_service.dart';
import '../company/services/connectivity_service.dart';
import '../company/session/company_session_manager.dart';
import '../security/secure_storage_service.dart';

/// The account that was signed in before an "add account" attempt began, kept
/// so it can be put back if the new one is refused.
///
/// Signing in to the new account overwrites the stored session on the spot
/// (`CompanySessionManager.loginAndSaveSession`), but the app may then reject
/// it — the server has no Manufacturing module, or the user may not use it. By
/// then the account the user was working in is gone from local storage, so
/// without a rollback "going back" would land them in an app that is signed in
/// to a refused account, or signed in to nothing.
class PreviousAccount {
  const PreviousAccount({
    required this.session,
    required this.url,
    required this.database,
  });

  final SessionModel session;
  final String url;
  final String database;

  /// Snapshots the account that is signed in right now.
  ///
  /// Taken when the new credentials are submitted rather than when the flow
  /// started: Odoo 19+ rotates the session id of a live session, and the id
  /// stored a moment ago is the one that still works. [fallback] is the
  /// session the flow was opened with, used if none can be read.
  static Future<PreviousAccount?> capture({SessionModel? fallback}) async {
    final prefs = await SharedPreferences.getInstance();
    final session = await CompanySessionManager.getCurrentSession() ?? fallback;
    if (session == null || session.sessionId.isEmpty) return null;

    final url = prefs.getString('url') ?? '';
    final database = prefs.getString('database') ?? '';
    if (url.isEmpty || database.isEmpty) return null;

    return PreviousAccount(session: session, url: url, database: database);
  }

  /// Whether the given address and login are this very account.
  bool isAccount({
    required String url,
    required String database,
    required String? userLogin,
  }) =>
      url == this.url &&
      database == this.database &&
      (userLogin ?? '') == (session.userLogin ?? '');

  /// Forgets the refused account and signs the previous one back in.
  ///
  /// [addedUrl] and [addedDatabase] identify the refused account together with
  /// the login currently stored for it. Its saved entry and its password are
  /// removed — unless it is in fact the previous account (adding an account
  /// that is already there), whose entry must survive.
  ///
  /// The previous session is written back with the same calls the login used
  /// to write the new one, so both always cover the same keys.
  ///
  /// [storage], [secureStorage] and [reloadSession] can be replaced in tests.
  Future<void> restore({
    required String addedUrl,
    required String addedDatabase,
    StorageService? storage,
    SecureStorageService? secureStorage,
    Future<void> Function(PreviousAccount account)? reloadSession,
  }) async {
    final store = storage ?? StorageService();
    final secrets = secureStorage ?? SecureStorageService();
    final prefs = await SharedPreferences.getInstance();

    final addedLogin = prefs.getString('userLogin') ?? '';
    final refusedIsPrevious = isAccount(
      url: addedUrl,
      database: addedDatabase,
      userLogin: addedLogin,
    );

    if (!refusedIsPrevious && addedLogin.isNotEmpty) {
      await store.removeAccountByIdentity(
        url: addedUrl,
        database: addedDatabase,
        userLogin: addedLogin,
      );
      await secrets.deletePassword(
        url: addedUrl,
        database: addedDatabase,
        username: addedLogin,
      );
    }

    await store.saveSession(session);
    await store.saveLoginState(isLoggedIn: true, database: database, url: url);
    await prefs.setString('selectedDatabase', database);

    await (reloadSession ?? _reloadSession)(this);
  }

  static Future<void> _reloadSession(PreviousAccount account) async {
    await CompanySessionManager.clearSessionCache();
    await CompanySessionManager.forceRefreshFromPrefs();
    ConnectivityService.instance.setCurrentServerUrl(account.url);
  }
}
