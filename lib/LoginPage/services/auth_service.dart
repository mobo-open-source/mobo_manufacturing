import 'dart:convert';

import 'package:odoo_rpc/odoo_rpc.dart';
import '../../core/network/odoo_user_agent_client.dart';
import '../../core/security/biometric_service.dart';
import '../../core/network/io_client.dart';
import '../../shared/utils/access_errors.dart';
import '../../shared/utils/database_expiry.dart';
import '../models/auth_model.dart';
import '../models/session_model.dart';

/// Marker thrown when the password alone cannot open a session because the
/// account has a second factor; the login flow matches on it ("two factor").
const String kTwoFactorRequiredError = 'Two factor authentication required';

/// Returns true when [error] is the [kTwoFactorRequiredError] marker.
bool isTwoFactorRequiredError(Object error) =>
    error.toString().toLowerCase().contains('two factor');

/// Handles authentication and session management operations.
///
/// Provides:
/// • Biometric authentication support
/// • Odoo session authentication (password or session reuse)
/// • Session validation and retrieval
/// • Server version parsing for feature compatibility
/// • Company and permission context extraction
///
/// Used by controllers and session managers to establish and validate
/// authenticated user sessions.
class AuthService {
  /// Device biometrics (fingerprint / face) behind App Lock.
  final BiometricService _biometrics = BiometricService();

  /// Asks for the device biometrics to open the app.
  ///
  /// Returns:
  /// • AuthenticationResult.success → Authentication passed
  /// • AuthenticationResult.failure → Authentication rejected or cancelled
  /// • AuthenticationResult.unavailable → The device has no lock left; App
  ///   Lock has been switched off
  /// • AuthenticationResult.error → Unexpected authentication error
  Future<AuthenticationResult> authenticateWithBiometrics() =>
      _biometrics.unlock();

  /// Extracts the major version number from server version string.
  ///
  /// Example:
  /// • "17.0+e" → 17
  /// • "16.3" → 16
  ///
  /// Returns 0 if parsing fails or version string is invalid.
  int parseMajorVersion(String? serverVersion) {
    if (serverVersion == null || serverVersion.isEmpty) return 0;
    final match = RegExp(r'(\d{1,2})').firstMatch(serverVersion);
    if (match != null) {
      return int.tryParse(match.group(1)!) ?? 0;
    }
    return 0;
  }

  /// Retrieves session metadata from server using existing session ID.
  ///
  /// Calls Odoo session endpoint and returns raw session data.
  ///
  /// Parameters:
  /// • url → Odoo server base URL
  /// • sessionId → Existing session cookie value
  ///
  /// Returns:
  /// Map containing session information such as:
  /// • user id
  /// • username
  /// • language
  /// • timezone
  /// • server version
  Future<Map<String, dynamic>> getSessionInfo(
    String url,
    String sessionId,
  ) async {
    final response = await ioClient.post(
      Uri.parse('$url/web/session/get_session_info'),
      headers: {
        'Content-Type': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'Origin': url,
        'Cookie': 'session_id=$sessionId',
      },
      body: jsonEncode({
        "jsonrpc": "2.0",
        "method": "call",
        "params": {},
        "id": 1,
      }),
    );

    final data = jsonDecode(response.body);
    final result = data is Map ? data['result'] : null;
    if (result is! Map) {
      // An unusable cookie is answered with a JSON-RPC error (code 100 on
      // 17-20) and no `result`; say so instead of failing on the cast.
      final error = data is Map ? data['error'] : null;
      final reason = error is Map
          ? (error['data'] is Map ? error['data']['message'] : null) ??
                error['message']
          : null;
      throw Exception('Session expired${reason == null ? '' : ': $reason'}');
    }
    return Map<String, dynamic>.from(result);
  }

  /// Executes authenticated Odoo RPC call using existing session cookie.
  ///
  /// Used when session is already established and authentication
  /// via password is not required.
  ///
  /// Parameters:
  /// • url → Server base URL
  /// • sessionId → Session cookie value
  /// • payload → Odoo JSON-RPC payload
  ///
  /// Returns:
  /// RPC call result data.
  ///
  /// Throws:
  /// • Server RPC error if response contains error payload.
  Future<dynamic> callKwWithSession({
    required String url,
    required String sessionId,
    required Map<String, dynamic> payload,
  }) async {
    final res = await ioClient.post(
      Uri.parse('$url/web/dataset/call_kw'),
      headers: {
        'Content-Type': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'Cookie': 'session_id=$sessionId',
      },
      body: jsonEncode(payload),
    );

    final data = jsonDecode(res.body);
    if (data['error'] != null) throw data['error'];
    return data['result'];
  }

  /// Normalizes company data returned from Odoo RPC responses.
  ///
  /// Supports:
  /// • Many2one list format → [id, name]
  /// • Map format → {id, display_name}
  ///
  /// Returns:
  /// Map containing normalized:
  /// • id → Company ID
  /// • name → Company display name
  Map<String, dynamic>? _parseCompany(dynamic value) {
    if (value == null) return null;

    if (value is List && value.length >= 2) {
      return {'id': value[0], 'name': value[1]};
    }

    if (value is Map) {
      return {
        'id': value['id'],
        'name': value['display_name'] ?? value['name'],
      };
    }
    return null;
  }

  /// Checks whether [userId] is a portal / public (share) user.
  ///
  /// Portal users can never reach the Manufacturing back-end, so login is
  /// stopped for them before the module and group checks — which they are not
  /// allowed to read anyway, and which would otherwise surface as a generic
  /// error instead of a clear "portal user" message.
  ///
  /// [callKw] performs the RPC using whichever transport the caller
  /// authenticated with (raw session cookie or [OdooClient]).
  ///
  /// Returns:
  /// • true → Server confirmed the account is a share (portal/public) user
  /// • false → Internal user, or the flag could not be read (fails open so a
  ///   permission quirk never blocks a legitimate internal user)
  Future<bool> _isShareUser(
    int userId,
    Future<dynamic> Function(Map<String, dynamic> params) callKw,
  ) async {
    try {
      final result = await callKw({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [userId],
          ['share'],
        ],
        'kwargs': {},
      });
      if (result is List && result.isNotEmpty) {
        return result[0]['share'] == true;
      }
    } catch (_) {
      // Unreadable is not a portal user: see above.
    }
    return false;
  }

  /// Authenticates user with Odoo server and builds application session model.
  ///
  /// Supports two authentication modes:
  /// • Session reuse (sessionId provided)
  /// • Username/password authentication
  ///
  /// Performs:
  /// • Session validation
  /// • User information retrieval
  /// • Company context extraction
  /// • Permission checks (system group)
  /// • Allowed company list retrieval
  /// • Server version compatibility handling
  ///
  /// Parameters:
  /// • url → Odoo server URL
  /// • database → Database name
  /// • username → Login username
  /// • password → Login password
  /// • sessionId → Optional existing session cookie
  ///
  /// Returns:
  /// • SessionModel → Valid authenticated session
  /// • null → Authentication failed or session invalid
  ///
  /// Throws:
  /// • Rethrows underlying network or RPC errors.
  Future<SessionModel?> authenticateOdoo({
    required String url,
    required String database,
    required String username,
    required String password,
    sessionId,
  }) async {
    try {
      final client = OdooClient(url, httpClient: OdooUserAgentClient());
      final OdooSession session;
      int userId = 0;
      if (sessionId != null) {
        final sessionInfo = await getSessionInfo(url, sessionId);

        // First thing once the session is accepted: an expired database is
        // refused before any other check, and before anything is saved. The
        // date is already in this answer, so no extra request is needed.
        if (DatabaseExpiry.hasExpired(sessionInfo['expiration_date'])) {
          throw const DatabaseExpiredException();
        }

        final int userId = sessionInfo['uid'];
        final String serverVersion = sessionInfo['server_version'];
        final userContext = sessionInfo['user_context'];
        final int majorVersion = parseMajorVersion(serverVersion);

        // A session cookie left over from another account (or created for a
        // trusted device without this code ever being checked) must not be
        // accepted as proof that this login's credentials were verified.
        final sessionUsername = sessionInfo['username'];
        if (sessionUsername is String &&
            sessionUsername.isNotEmpty &&
            sessionUsername.toLowerCase() != username.trim().toLowerCase()) {
          throw Exception(kSessionMismatchError);
        }

        // Portal users are refused before the module/group checks, which they
        // have no read access to — otherwise this surfaces as a generic RPC
        // error instead of a clear "portal user" message.
        final isInternalUser = sessionInfo['is_internal_user'];
        final bool isPortalUser = isInternalUser is bool
            ? !isInternalUser
            : await _isShareUser(
                userId,
                (params) => callKwWithSession(
                  url: url,
                  sessionId: sessionId,
                  payload: {
                    "jsonrpc": "2.0",
                    "method": "call",
                    "params": params,
                    "id": 1,
                  },
                ),
              );
        if (isPortalUser) {
          throw Exception(kPortalUserAccessDeniedError);
        }

        final moduleCount = await callKwWithSession(
          url: url,
          sessionId: sessionId,
          payload: {
            "jsonrpc": "2.0",
            "method": "call",
            "params": {
              "model": "ir.module.module",
              "method": "search_count",
              "args": [
                [
                  ["name", "=", "mrp"],
                  ["state", "=", "installed"],
                ],
              ],
              "kwargs": {},
            },
            "id": 1,
          },
        );

        if ((moduleCount ?? 0) <= 0) {
          throw Exception("Module Not Installed");
        }

        final userData = await callKwWithSession(
          url: url,
          sessionId: sessionId,
          payload: {
            "jsonrpc": "2.0",
            "method": "call",
            "params": {
              "model": "res.users",
              "method": "read",
              "args": [
                [userId],
                ["company_id"],
              ],
              "kwargs": {},
            },
            "id": 1,
          },
        );

        final company = _parseCompany(userData[0]['company_id']);
        bool isSystem = false;
        if (majorVersion >= 18) {
          isSystem =
              await callKwWithSession(
                url: url,
                sessionId: sessionId,
                payload: {
                  "jsonrpc": "2.0",
                  "method": "call",
                  "params": {
                    "model": "res.users",
                    "method": "has_group",
                    "args": [userId, "base.group_system"],
                    "kwargs": {},
                  },
                  "id": 1,
                },
              ) ==
              true;
        } else {
          isSystem =
              await callKwWithSession(
                url: url,
                sessionId: sessionId,
                payload: {
                  "jsonrpc": "2.0",
                  "method": "call",
                  "params": {
                    "model": "res.users",
                    "method": "has_group",
                    "args": ["base.group_system"],
                    "kwargs": {},
                  },
                  "id": 1,
                },
              ) ==
              true;
        }

        bool isManufacturingManager = false;
        bool isManufacturingUser = false;
        if (majorVersion >= 18) {
          isManufacturingManager =
              await callKwWithSession(
                url: url,
                sessionId: sessionId,
                payload: {
                  "jsonrpc": "2.0",
                  "method": "call",
                  "params": {
                    "model": "res.users",
                    "method": "has_group",
                    "args": [userId, "mrp.group_mrp_manager"],
                    "kwargs": {},
                  },
                  "id": 1,
                },
              ) ==
              true;

          isManufacturingUser =
              await callKwWithSession(
                url: url,
                sessionId: sessionId,
                payload: {
                  "jsonrpc": "2.0",
                  "method": "call",
                  "params": {
                    "model": "res.users",
                    "method": "has_group",
                    "args": [userId, "mrp.group_mrp_user"],
                    "kwargs": {},
                  },
                  "id": 1,
                },
              ) ==
              true;
        } else {
          isManufacturingManager =
              await callKwWithSession(
                url: url,
                sessionId: sessionId,
                payload: {
                  "jsonrpc": "2.0",
                  "method": "call",
                  "params": {
                    "model": "res.users",
                    "method": "has_group",
                    "args": ["mrp.group_mrp_manager"],
                    "kwargs": {},
                  },
                  "id": 1,
                },
              ) ==
              true;

          isManufacturingUser =
              await callKwWithSession(
                url: url,
                sessionId: sessionId,
                payload: {
                  "jsonrpc": "2.0",
                  "method": "call",
                  "params": {
                    "model": "res.users",
                    "method": "has_group",
                    "args": ["mrp.group_mrp_user"],
                    "kwargs": {},
                  },
                  "id": 1,
                },
              ) ==
              true;
        }

        if (!isManufacturingManager && !isManufacturingUser) {
          throw Exception(kManufacturingAccessDeniedError);
        }

        List<int> allowedCompanyIds = [];
        if (majorVersion >= 13) {
          final companiesRes = await callKwWithSession(
            url: url,
            sessionId: sessionId,
            payload: {
              "jsonrpc": "2.0",
              "method": "call",
              "params": {
                "model": "res.users",
                "method": "read",
                "args": [
                  [userId],
                  ["company_ids"],
                ],
                "kwargs": {},
              },
              "id": 1,
            },
          );

          if (companiesRes is List && companiesRes.isNotEmpty) {
            allowedCompanyIds =
                (companiesRes[0]['company_ids'] as List?)?.cast<int>() ?? [];
          }
        }

        return SessionModel(
          sessionId: sessionId,
          userId: userId,
          userLogin: sessionInfo['username'],
          userName: sessionInfo['name'],
          serverVersion: serverVersion,
          version: majorVersion,
          // `session_info` has no top-level `lang` / `tz` in any version; they
          // live in `user_context` (17-20: web/models/ir_http.py#session_info).
          userLang: userContext is Map && userContext['lang'] is String
              ? userContext['lang']
              : sessionInfo['lang'],
          userTimezone: userContext is Map && userContext['tz'] is String
              ? userContext['tz']
              : (sessionInfo['tz'] is String ? sessionInfo['tz'] : 'UTC'),
          partnerId: sessionInfo['partner_id'],
          companyId: company?['id'],
          companyName: company?['name'],
          isSystem: isSystem,
          allowedCompanyIds: allowedCompanyIds,
        );
      } else {
        try {
          session = await client.authenticate(database, username, password);
        } on TypeError {
          // For an account with a second factor, `/web/session/authenticate`
          // answers `{"uid": null}` with no `session_info` on every version
          // (17-20: web/controllers/session.py), which odoo_rpc then fails to
          // read. The code has to go through `/web/login/totp` instead.
          throw Exception(kTwoFactorRequiredError);
        }

        // First thing once the password is accepted: an expired database is
        // refused before any other check, and before anything is saved. The
        // client's own `authenticate` drops `expiration_date` from the session
        // info, so it takes one more request to read it.
        if (await DatabaseExpiry.isExpired(client)) {
          throw const DatabaseExpiredException();
        }

        userId = session.userId;

        // Portal users are refused before the module/group checks, which
        // they have no read access to — otherwise this surfaces as a
        // generic RPC error instead of a clear "portal user" message.
        final isPortalUser = await _isShareUser(
          userId,
          (params) => client.callKw(params),
        );
        if (isPortalUser) {
          throw Exception(kPortalUserAccessDeniedError);
        }

        final moduleCount = await client.callKw({
          'model': 'ir.module.module',
          'method': 'search_count',
          'args': [
            [
              ['name', '=', 'mrp'],
              ['state', '=', 'installed'],
            ],
          ],
          'kwargs': {},
        });

        if ((moduleCount ?? 0) <= 0) {
          throw Exception("Module Not Installed");
        }

        final userData = await client.callKw({
          'model': 'res.users',
          'method': 'read',
          'args': [
            [userId],
            ['company_id'],
          ],
          'kwargs': {},
        });
        final int majorVersion = parseMajorVersion(session.serverVersion);

        bool isSystem = false;

        if (majorVersion >= 18) {
          isSystem = await client.callKw({
            'model': 'res.users',
            'method': 'has_group',
            'args': [session.userId, 'base.group_system'],
            'kwargs': {},
          });
        } else {
          isSystem = await client.callKw({
            'model': 'res.users',
            'method': 'has_group',
            'args': ['base.group_system'],
            'kwargs': {},
          });
        }

        bool isManufacturingManager = false;
        bool isManufacturingUser = false;

        if (majorVersion >= 18) {
          isManufacturingManager =
              await client.callKw({
                'model': 'res.users',
                'method': 'has_group',
                'args': [session.userId, 'mrp.group_mrp_manager'],
                'kwargs': {},
              }) ==
              true;

          isManufacturingUser =
              await client.callKw({
                'model': 'res.users',
                'method': 'has_group',
                'args': [session.userId, 'mrp.group_mrp_user'],
                'kwargs': {},
              }) ==
              true;
        } else {
          isManufacturingManager =
              await client.callKw({
                'model': 'res.users',
                'method': 'has_group',
                'args': ['mrp.group_mrp_manager'],
                'kwargs': {},
              }) ==
              true;

          isManufacturingUser =
              await client.callKw({
                'model': 'res.users',
                'method': 'has_group',
                'args': ['mrp.group_mrp_user'],
                'kwargs': {},
              }) ==
              true;
        }

        if (!isManufacturingManager && !isManufacturingUser) {
          throw Exception(kManufacturingAccessDeniedError);
        }

        List<int> allowedCompanyIds = [];
        if (majorVersion >= 13) {
          final companiesRes = await client.callKw({
            'model': 'res.users',
            'method': 'read',
            'args': [
              [session.userId],
              ['company_ids'],
            ],
            'kwargs': {},
          });
          if (companiesRes is List && companiesRes.isNotEmpty) {
            allowedCompanyIds =
                (companiesRes[0]['company_ids'] as List?)?.cast<int>() ?? [];
          }
        }
        return SessionModel(
          sessionId: session.id,
          userName: session.userName,
          userLogin: session.userLogin.toString(),
          userId: session.userId,
          serverVersion: session.serverVersion,
          userLang: session.userLang,
          partnerId: session.partnerId,
          userTimezone: session.userTz,
          companyId: userData.isNotEmpty ? userData[0]['company_id'][0] : null,
          companyName: userData.isNotEmpty
              ? userData[0]['company_id'][1]
              : null,
          isSystem: isSystem,
          version: majorVersion,
          allowedCompanyIds: allowedCompanyIds,
        );
      }
    } catch (e) {
      rethrow;
    }
  }
}
