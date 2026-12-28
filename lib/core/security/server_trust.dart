import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

/// A server certificate the device does not trust, offered to the user.
class UntrustedCertificate {
  const UntrustedCertificate({
    required this.server,
    required this.fingerprint,
    required this.isReplacement,
    this.subject = '',
    this.issuer = '',
    this.validUntil,
  });

  /// `host:port` the certificate was presented by.
  final String server;

  /// SHA-256 of the certificate, as `AB:CD:…`.
  final String fingerprint;

  /// Whether another certificate was approved for [server] before.
  final bool isReplacement;

  final String subject;
  final String issuer;
  final DateTime? validUntil;
}

/// The server's certificate is not trusted and the user did not approve it.
class UntrustedCertificateException extends HandshakeException {
  const UntrustedCertificateException() : super(userMessage);

  static const String userMessage =
      "This server's security certificate is not trusted, so the connection "
      'was stopped. If you know this server, try again and approve its '
      'certificate; otherwise contact your administrator.';
}

/// Which server certificates the app accepts beyond those the device trusts.
///
/// On-premise Odoo servers often use a self-signed certificate. Rather than
/// accept every certificate, which would let anyone on the network read the
/// password, the user approves one certificate for one server. The approval
/// covers that exact certificate at that `host:port` and nothing else.
///
/// [install] applies this to every `dart:io` client of the current isolate.
/// An isolate that does not call it only accepts what the device trusts.
class ServerTrust {
  const ServerTrust._();

  static const String prefsKey = 'trusted_certificates';

  /// A chain can be refused for more than one certificate, one at a time.
  static const int _maxApprovals = 3;

  static Map<String, List<String>> _approved = {};
  static final Map<String, Future<bool>> _asking = {};
  static final Set<String> _declined = {};

  /// The answer about the last certificate refused, per server. Kept after it
  /// is given: it can arrive before the failed handshake is reported.
  static final Map<String, Future<bool>> _answers = {};

  /// Asks the user about a certificate. Null (the background isolate, tests)
  /// means nobody can be asked, and the certificate is refused.
  static Future<bool> Function(UntrustedCertificate certificate)? onUntrusted;

  /// Loads the approved certificates and applies them to every [HttpClient]
  /// created from now on.
  static Future<void> install() async {
    await load();
    HttpOverrides.global = _TrustHttpOverrides();
  }

  /// Reads the approved certificates from local storage.
  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _approved = _decode(prefs.getString(prefsKey));
    _asking.clear();
    _answers.clear();
    _declined.clear();
  }

  static Map<String, List<String>> _decode(String? raw) {
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>).map(
        (server, prints) => MapEntry(server, (prints as List).cast<String>()),
      );
    } catch (_) {
      // Unreadable approvals are no approvals: the user is asked again.
      return {};
    }
  }

  /// Servers with an approved certificate, and its fingerprints.
  static Map<String, List<String>> get approved => Map.unmodifiable(_approved);

  /// Withdraws every approval given for [server].
  static Future<void> forget(String server) async {
    _approved.remove(server);
    await _save();
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, jsonEncode(_approved));
  }

  static String serverKey(String host, int port) =>
      '${host.toLowerCase()}:$port';

  static String fingerprintOf(Uint8List der) => sha256
      .convert(der)
      .bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(':');

  /// Whether the certificate [der] was approved for this server.
  static bool isApproved(Uint8List der, String host, int port) =>
      _approved[serverKey(host, port)]?.contains(fingerprintOf(der)) ?? false;

  /// The [HttpClient.badCertificateCallback] of every client.
  ///
  /// It has to answer at once, so an unknown certificate is refused while the
  /// user is asked; [withApproval] waits for the answer and tries again.
  static bool accepts(X509Certificate certificate, String host, int port) {
    if (isApproved(certificate.der, host, port)) return true;
    _answers[serverKey(host, port)] = ask(
      host: host,
      port: port,
      der: certificate.der,
      subject: certificate.subject,
      issuer: certificate.issuer,
      validUntil: certificate.endValidity,
    );
    return false;
  }

  /// Asks the user to approve a certificate, once per certificate: requests
  /// that fail together share one question, and a "no" is remembered until
  /// the server is looked up again or the app restarts.
  static Future<bool> ask({
    required String host,
    required int port,
    required Uint8List der,
    String subject = '',
    String issuer = '',
    DateTime? validUntil,
  }) {
    final server = serverKey(host, port);
    final running = _asking[server];
    if (running != null) return running;

    final fingerprint = fingerprintOf(der);
    final question = onUntrusted;
    if (question == null || _declined.contains('$server|$fingerprint')) {
      return Future.value(false);
    }

    // Deferred: the TLS callback this runs in must return first.
    return _asking[server] =
        Future(() async {
          final approved = await question(
            UntrustedCertificate(
              server: server,
              fingerprint: fingerprint,
              isReplacement: _approved.containsKey(server),
              subject: subject,
              issuer: issuer,
              validUntil: validUntil,
            ),
          );
          if (approved) {
            await approve(server, fingerprint);
          } else {
            _declined.add('$server|$fingerprint');
          }
          return approved;
        }).whenComplete(() {
          // A block: returning the removed future would make it wait for itself.
          _asking.remove(server);
        });
  }

  /// Records [fingerprint] as accepted for [server].
  @visibleForTesting
  static Future<void> approve(String server, String fingerprint) async {
    final known = _approved.putIfAbsent(server, () => []);
    if (!known.contains(fingerprint)) known.add(fingerprint);
    await _save();
  }

  /// Runs [request], which connects to [uri], and runs it again once the user
  /// has approved the server's certificate.
  ///
  /// Throws [UntrustedCertificateException] when the user does not. For the
  /// screens where a server is chosen, so a "no" given earlier is asked again.
  static Future<T> withApproval<T>(
    Uri uri,
    Future<T> Function() request,
  ) async {
    final server = serverKey(uri.host, uri.port);
    _declined.removeWhere((entry) => entry.startsWith('$server|'));

    for (var attempt = 0; ; attempt++) {
      _answers.remove(server);
      try {
        return await request();
      } on HandshakeException {
        final answer = _answers[server];
        // Not refused by us: the server does not speak TLS here.
        if (answer == null) rethrow;
        if (attempt >= _maxApprovals || !await answer) {
          throw const UntrustedCertificateException();
        }
      }
    }
  }
}

class _TrustHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..badCertificateCallback = ServerTrust.accepts;
}
