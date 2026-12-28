import 'package:equatable/equatable.dart';

import '../../models/session_model.dart';

/// Represents the state of the login flow.
///
/// Holds UI-related login data such as:
/// • Loading status
/// • Available database list
/// • Selected database
/// • Error messages
///
/// Extends [Equatable] for efficient state comparison in Bloc.
class LoginState extends Equatable {
  final bool loading;
  final List<String> databases;
  final String? selectedDatabase;
  final String? error;

  /// True when the server-side check found the required Manufacturing
  /// module (`mrp`) is not installed. Surfaced as a blocking dialog rather
  /// than the inline [error] text used for other failures (e.g. access
  /// denied).
  final bool moduleMissing;

  /// True when the server confirmed the account cannot use the Manufacturing
  /// app — either it lacks both `mrp` groups or it is a portal user. Surfaced
  /// as a blocking "Access Denied" dialog rather than inline [error] text.
  final bool accessDenied;

  /// True when the refused account is a portal / public (share) user, so the
  /// Access Denied dialog can say so explicitly. Only meaningful together
  /// with [accessDenied].
  final bool isPortalUser;

  /// True when the server confirmed the signed-in database has expired. The
  /// credentials screen leaves for the server screen and shows the message
  /// there, since nothing on this screen can fix it.
  final bool databaseExpired;

  /// Creates a [LoginState].
  const LoginState({
    this.loading = false,
    this.databases = const [],
    this.selectedDatabase,
    this.error,
    this.moduleMissing = false,
    this.accessDenied = false,
    this.isPortalUser = false,
    this.databaseExpired = false,
  });

  /// Returns a new [LoginState] with updated values.
  ///
  /// Any parameter left null will retain its previous value,
  /// except [error], which is overwritten directly.
  LoginState copyWith({
    bool? loading,
    List<String>? databases,
    String? selectedDatabase,
    String? error,
    bool? moduleMissing,
    bool? accessDenied,
    bool? isPortalUser,
    bool? databaseExpired,
  }) {
    return LoginState(
      loading: loading ?? this.loading,
      databases: databases ?? this.databases,
      selectedDatabase: selectedDatabase ?? this.selectedDatabase,
      error: error,
      moduleMissing: moduleMissing ?? this.moduleMissing,
      accessDenied: accessDenied ?? this.accessDenied,
      isPortalUser: isPortalUser ?? this.isPortalUser,
      databaseExpired: databaseExpired ?? this.databaseExpired,
    );
  }

  @override
  List<Object?> get props => [
    loading,
    databases,
    selectedDatabase,
    error,
    moduleMissing,
    accessDenied,
    isPortalUser,
    databaseExpired,
  ];
}

/// State emitted when login is successful.
///
/// Contains the authenticated user session data.
class LoginSuccess extends LoginState {
  final SessionModel session;

  /// Creates a [LoginSuccess] state.
  const LoginSuccess(this.session);
}
