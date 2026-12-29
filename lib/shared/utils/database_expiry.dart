/// Detects an Odoo Enterprise database whose subscription has expired.
///
/// Enterprise's `web_enterprise` module adds `expiration_date` to the session
/// info of internal users (`/web/session/get_session_info`); Community never
/// sends it, so a Community database is never "expired". The server only
/// reveals the date to an authenticated user, so the check cannot run when the
/// database is picked — it runs right after the password (or code) is accepted.
///
/// Every failure to read the date lets the user in: only a definite "expired"
/// blocks anyone.
library;

import 'dart:async';

import 'package:odoo_rpc/odoo_rpc.dart';

/// Thrown when a signed-in user's database has expired.
///
/// The UI layer matches on the type (never on the text — the message contains
/// "database", which the error classifiers read as "wrong database").
class DatabaseExpiredException implements Exception {
  const DatabaseExpiredException();

  /// Shown wherever the expiry is reported.
  static const String message =
      'This database has expired. Please contact your administrator or Odoo '
      'to renew the subscription.';

  @override
  String toString() => message;
}

/// Reads and judges `expiration_date`.
class DatabaseExpiry {
  const DatabaseExpiry._();

  /// How long the probe may take before the user is let in.
  static const Duration probeTimeout = Duration(seconds: 10);

  static final RegExp _format = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}):(\d{2}))?',
  );

  /// Whether [value] — the raw `expiration_date` — is a date that has passed.
  ///
  /// Follows the Odoo web client: `Math.round(daysLeft) <= 0` where
  /// `daysLeft = (expiry - nowUTC) / 86400s`, so less than 12 hours left counts
  /// as expired and exactly 12 hours left does not.
  ///
  /// Only a `String` in `YYYY-MM-DD` or `YYYY-MM-DD HH:MM:SS` form (UTC;
  /// anything after the seconds is ignored) counts. `null`, `false`, an empty
  /// string and any other value are "not expired", as is a date that matches
  /// the format but does not exist (month 13, 30 February).
  ///
  /// [now] can be replaced in tests.
  static bool hasExpired(Object? value, {DateTime? now}) {
    if (value is! String) return false;

    final match = _format.firstMatch(value);
    if (match == null) return false;

    final parts = [
      for (var i = 1; i <= 6; i++) int.tryParse(match.group(i) ?? '') ?? 0,
    ];
    final expiry = DateTime.utc(
      parts[0],
      parts[1],
      parts[2],
      parts[3],
      parts[4],
      parts[5],
    );

    // `DateTime.utc` rolls an impossible date over to the next month, so the
    // components have to survive the round trip.
    if (expiry.year != parts[0] ||
        expiry.month != parts[1] ||
        expiry.day != parts[2] ||
        expiry.hour != parts[3] ||
        expiry.minute != parts[4] ||
        expiry.second != parts[5]) {
      return false;
    }

    final untilExpiry = expiry.difference((now ?? DateTime.now()).toUtc());
    final daysLeft = untilExpiry.inMicroseconds / Duration.microsecondsPerDay;
    return daysLeft.round() <= 0;
  }

  /// The testable core of [isExpired].
  ///
  /// Reads `expiration_date` from the session info. Only when that call itself
  /// throws does it fall back to `ir.config_parameter`
  /// (`database.expiration_date`) — a session-info answer without the key
  /// (Community), with a `false` value, or that is not a map at all means "no
  /// expiry" and the parameter is not read. Any error means "not expired".
  static Future<bool> check({
    required Future<dynamic> Function() readSessionInfo,
    required Future<dynamic> Function() readParameter,
    DateTime? now,
  }) async {
    try {
      dynamic sessionInfo;
      try {
        sessionInfo = await readSessionInfo();
      } catch (_) {
        return hasExpired(await readParameter(), now: now);
      }
      if (sessionInfo is! Map) return false;
      return hasExpired(sessionInfo['expiration_date'], now: now);
    } catch (_) {
      return false;
    }
  }

  /// Whether the database [client] is signed in to has expired.
  ///
  /// Goes straight to `callRPC` / `callKw` on the authenticated client rather
  /// than through `CompanySessionManager.callWithSession`, which answers an
  /// auth-looking error with a silent password login — a probe must never
  /// sign anyone in. Gives up (not expired) after [probeTimeout].
  static Future<bool> isExpired(OdooClient client) {
    return check(
      readSessionInfo: () =>
          client.callRPC('/web/session/get_session_info', 'call', {}),
      readParameter: () => client.callKw({
        'model': 'ir.config_parameter',
        'method': 'get_param',
        'args': ['database.expiration_date'],
        'kwargs': {},
      }),
    ).timeout(probeTimeout, onTimeout: () => false);
  }
}
