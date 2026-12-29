import '../../../LoginPage/models/session_model.dart';
import '../session/company_session_manager.dart';

/// Service layer for handling session-related operations in the app.
/// Provides methods for user login and retrieving the current saved session.
/// Acts as a wrapper around CompanySessionManager for session management.
class SessionService {
  /// Signs in with [userLogin] and [password], or adopts [sessionId] when the
  /// account is already signed in on [database] (a server that picks its own
  /// database signs in through its login form).
  Future<bool> login({
    required String serverUrl,
    required String database,
    required String userLogin,
    required String password,
    String? sessionId,
  }) {
    return CompanySessionManager.loginAndSaveSession(
      serverUrl: serverUrl,
      database: database,
      userLogin: userLogin,
      password: password,
      existingSessionId: sessionId,
    );
  }

  Future<SessionModel?> getSession() {
    return CompanySessionManager.getCurrentSession();
  }
}
