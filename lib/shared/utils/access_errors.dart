/// Markers and messages for the two ways an account can be refused entry to
/// the Manufacturing app.
///
/// The services throw the markers; the UI layer matches on them and shows the
/// "Access Denied" dialog (see `shared/widgets/access_denied_dialog.dart`).
library;

/// Thrown when the authenticated user has neither `mrp.group_mrp_manager`
/// nor `mrp.group_mrp_user`.
const String kManufacturingAccessDeniedError =
    'MANUFACTURING_MODULE_ACCESS_DENIED';

/// Thrown when the authenticated user is a portal / public (share) user,
/// which can never reach the Manufacturing back-end.
const String kPortalUserAccessDeniedError = 'PORTAL_USER_ACCESS_DENIED';

/// Thrown when a session cookie authenticates as a different account than
/// the one whose credentials/TOTP code were submitted.
const String kSessionMismatchError = 'SESSION_USER_MISMATCH';

/// Message shown when Manufacturing access rights are missing.
const String kManufacturingAccessDeniedMessage =
    'Your account does not have Manufacturing Module Access. '
    'Please contact your administrator to update your Odoo access rights.';

/// Message shown when the account is a portal user.
const String kPortalUserAccessDeniedMessage =
    'Your account is a portal user and does not have access to this '
    'application. Please contact your administrator to update your Odoo '
    'access rights.';

/// Returns true when [error] carries the portal-user access marker.
bool isPortalUserAccessError(Object error) => error
    .toString()
    .toLowerCase()
    .contains(kPortalUserAccessDeniedError.toLowerCase());

/// Returns true when [error] carries either access-denied marker.
bool isAccessDeniedError(Object error) {
  final message = error.toString().toLowerCase();
  return message.contains(kManufacturingAccessDeniedError.toLowerCase()) ||
      message.contains(kPortalUserAccessDeniedError.toLowerCase());
}
