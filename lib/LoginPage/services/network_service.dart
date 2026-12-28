import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/network/device_user_agent.dart';
import '../../core/security/server_trust.dart';

/// Thrown when the server responds successfully but database listing is
/// disabled (Odoo returns a JSON-RPC error or a null result for
/// `/web/database/list`).
class DatabaseListingDisabledException implements Exception {
  final String message;
  DatabaseListingDisabledException(this.message);

  @override
  String toString() => message;
}

/// Thrown when the server answers with a redirect instead of data.
///
/// The usual cause is a server that only speaks `https://` and bounces
/// `http://` requests there. A POST cannot simply be replayed against the new
/// address — the session and every later call would have to switch scheme too —
/// so the redirect is reported, with where it points, for the user to act on.
class ServerRedirectException extends HttpException {
  ServerRedirectException(this.statusCode, this.location, Uri uri)
    : super(
        'Server redirected the request ($statusCode)'
        '${location == null ? '' : ' to $location'}',
        uri: uri,
      );

  final int statusCode;

  /// The `Location` header, if the server sent one.
  final String? location;

  /// `http://` or `https://` when the redirect names an absolute address, null
  /// for a relative or missing one.
  String? get redirectedProtocol {
    final target = Uri.tryParse(location ?? '');
    if (target == null || !target.hasScheme) return null;
    final scheme = target.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') ? '$scheme://' : null;
  }
}

/// Turns a failure from [NetworkService.fetchDatabaseList] into a message that
/// says what to change — most of them come down to the wrong `http://` /
/// `https://` for the address, which the user has to switch by hand.
///
/// [protocol] is the scheme the attempt was made with.
String describeConnectionError(Object error, {required String protocol}) {
  final isHttps = protocol == 'https://';
  final other = isHttps ? 'http://' : 'https://';

  if (error is ServerRedirectException) {
    final target = error.redirectedProtocol;
    if (target != null && target != protocol) {
      return 'This server redirects $protocol requests to $target. '
          'Switch the protocol to $target and try again.';
    }
    return 'The server redirected the request. Check the address, or try '
        'switching between http:// and https://.';
  }

  if (error is UntrustedCertificateException) {
    return UntrustedCertificateException.userMessage;
  }

  if (error is TlsException) {
    return isHttps
        ? 'Secure connection failed. The server may not support HTTPS at this '
              'address or port, or its certificate is invalid. If it is served '
              'over plain HTTP, switch the protocol to http://.'
        : 'The server answered with a secure connection. Switch the protocol '
              'to https://.';
  }

  if (error is DatabaseListingDisabledException) return error.message;

  if (error is SocketException) {
    final msg = error.toString().toLowerCase();
    if (msg.contains('failed host lookup') || msg.contains('host lookup')) {
      return 'Server not found. Please check the address for typos.';
    }
    if (msg.contains('connection refused')) {
      return 'Connection refused. Check the address and port, and that the '
          'server is running. If it uses another protocol, try $other.';
    }
    if (msg.contains('network is unreachable') ||
        msg.contains('no route to host')) {
      return 'No network connection. Please check your connection and try again.';
    }
    if (msg.contains('timed out')) {
      return 'Connection timed out. The server may be slow or unreachable.';
    }
    return 'Could not connect to the server. Check the address and your '
        'connection.';
  }

  if (error is TimeoutException) {
    return 'Connection timed out. The server may be slow or unreachable. '
        'Try switching between http:// and https://.';
  }

  if (error is FormatException) {
    return 'The server did not answer like Odoo. Check the address and port — '
        'a server that only accepts $other answers $protocol with a web page '
        'instead of data — then try switching the protocol to $other.';
  }

  return 'Could not reach the server. Check the address, and try switching '
      'between http:// and https://.';
}

/// Service responsible for handling network-level operations related to
/// server discovery and connectivity.
///
/// Provides utilities for:
/// • Server endpoint normalization
/// • Secure HTTP communication
/// • Database discovery via Odoo JSON-RPC endpoints
///
/// Uses low-level HttpClient for fine-grained timeout and certificate control.
class NetworkService {
  /// Fetches available database names from the server.
  ///
  /// Performs URL normalization before making a JSON-RPC request to
  /// the `/web/database/list` endpoint.
  ///
  /// URL Normalization:
  /// • Adds https scheme if missing
  /// • Removes trailing slash if present
  ///
  /// Network Configuration:
  /// • Connection timeout → 12 seconds
  /// • Idle timeout → 10 seconds
  /// • Max connections per host → 5
  /// • A certificate the device does not trust has to be approved by the user
  ///   ([ServerTrust]), else [UntrustedCertificateException] is thrown
  ///
  /// Parameters:
  /// • url → Base server URL or domain
  ///
  /// Returns:
  /// • `List<String>` → Available database names
  ///
  /// Throws:
  /// • The underlying network/parsing exception as-is (HandshakeException,
  ///   SocketException, TimeoutException, TlsException, FormatException,
  ///   HttpException, ...) so callers can react to the exact failure.
  /// • DatabaseListingDisabledException → When the server responds but
  ///   database listing is disabled.
  Future<List<String>> fetchDatabaseList(String url) =>
      ServerTrust.withApproval(_databaseListUri(url), () => _fetch(url));

  static Uri _databaseListUri(String url) {
    String normalizedUrl = url.trim();
    if (!normalizedUrl.startsWith('http://') &&
        !normalizedUrl.startsWith('https://')) {
      normalizedUrl = 'https://$normalizedUrl';
    }
    if (normalizedUrl.endsWith('/')) {
      normalizedUrl = normalizedUrl.substring(0, normalizedUrl.length - 1);
    }

    return Uri.parse('$normalizedUrl/web/database/list');
  }

  Future<List<String>> _fetch(String url) async {
    final HttpClient httpClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 10)
      ..maxConnectionsPerHost = 5;

    final uri = _databaseListUri(url);
    final String responseBody;
    try {
      final request = await httpClient.postUrl(uri);

      // dart:io follows only some redirects of a POST, and the answer worth
      // having is *where* it points (`http://` → `https://` means the server
      // only speaks https), so it is reported instead of half-followed.
      request.followRedirects = false;
      request.headers.set('Content-Type', 'application/json');
      request.headers.set(HttpHeaders.userAgentHeader, DeviceUserAgent.value);
      request.write(
        jsonEncode({'jsonrpc': '2.0', 'method': 'call', 'params': {}, 'id': 1}),
      );

      final response = await request.close();

      const redirects = {301, 302, 303, 307, 308};
      if (redirects.contains(response.statusCode)) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        throw ServerRedirectException(response.statusCode, location, uri);
      }

      responseBody = await response.transform(utf8.decoder).join();
    } finally {
      // Closed on every path: a failed request used to leave its client open.
      httpClient.close();
    }

    final jsonResponse = jsonDecode(responseBody);

    /// Odoo returns a JSON-RPC error object when DB listing is disabled.
    if (jsonResponse['error'] != null) {
      final serverError =
          jsonResponse['error']?['data']?['message'] ??
          jsonResponse['error']?['message'] ??
          jsonResponse['error'].toString();
      throw DatabaseListingDisabledException(
        'The listing database is currently disabled. $serverError',
      );
    }

    final result = jsonResponse['result'];
    if (result == null) {
      throw DatabaseListingDisabledException(
        'The listing database is currently disabled.',
      );
    }

    return (result as List).map((db) => db.toString()).toList();
  }
}
