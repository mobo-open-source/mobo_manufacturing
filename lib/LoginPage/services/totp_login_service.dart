import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The two-factor challenge is a plain Odoo form flow — `/web/login` followed
/// by `/web/login/totp`, both `type='http'` controllers guarded by a
/// session-bound CSRF token (`auth_totp/controllers/home.py`,
/// `odoo/http.py#validate_csrf`). Driving it over HTTP instead of through a
/// hidden browser is what makes the TOTP screen open instantly: a raw request
/// fetches only the small login markup, where a WebView additionally downloads
/// and executes `web.assets_frontend` — several hundred KB of JS and CSS,
/// across two page loads, with caching explicitly switched off. On iOS that was
/// the multi-second spinner users sat through before they could start typing a
/// code that expires in thirty seconds.
///
/// Each instance keeps its own connection and its own (empty) cookie state, so
/// a previously enrolled `td_id` trusted-device cookie can never travel with
/// these requests and skip the challenge.
class TotpLoginService {
  TotpLoginService({required String serverUrl, required this.database})
    : _base = _normalizeBase(serverUrl);

  final Uri _base;
  final String database;

  /// Odoo serves the login page to anything, but reverse proxies and WAFs in
  /// front of it routinely reject clients that do not look like browsers. The
  /// hidden WebView this replaces presented the same string.
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

  static const Duration _timeout = Duration(seconds: 20);

  /// Accepts the certificates the device trusts and those the user approved
  /// for this server (`ServerTrust`).
  late final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = _userAgent;

  bool _closed = false;

  /// Releases the underlying connection. Safe to call more than once.
  void close() {
    if (_closed) return;
    _closed = true;
    _http.close(force: true);
  }

  /// Establishes the partial (`pre_uid`) session the TOTP form is submitted
  /// against, and returns the cookie plus CSRF token needed to answer it.
  ///
  /// Safe to start the moment the screen opens — nothing here depends on the
  /// code the user has yet to read off their authenticator.
  Future<TotpChallenge> beginChallenge({
    required String username,
    required String password,
  }) async {
    final loginUrl = _base.replace(
      path: _path('/web/login'),
      queryParameters: {'db': database},
    );

    // `ensure_db()` answers the first hit on a cookieless session with a 302
    // back to the same URL purely to plant the session cookie, so redirects are
    // followed by hand with the cookie carried forward.
    final loginPage = await _follow(_Verb.get, loginUrl);

    if (_isDatabaseManager(loginPage.uri.path)) {
      throw const TotpFlowUnsupported('server asked for a database selection');
    }

    final csrf = _extractCsrf(loginPage.body);
    if (csrf == null || loginPage.sessionId == null) {
      throw const TotpFlowUnsupported('login form did not expose a CSRF token');
    }

    final submitted = await _send(
      _Verb.post,
      loginPage.uri,
      cookie: loginPage.sessionId,
      form: {
        'csrf_token': csrf,
        'db': database,
        'login': username,
        'password': password,
      },
    );

    final cookie = submitted.sessionId ?? loginPage.sessionId!;

    if (submitted.location == null) {
      // Some deployments render the challenge in place of redirecting to it.
      if (_hasTotpField(submitted.body)) {
        final inlineCsrf = _extractCsrf(submitted.body);
        if (inlineCsrf != null) {
          return TotpChallenge(
            sessionId: cookie,
            csrfToken: inlineCsrf,
            url: _base.replace(path: _path('/web/login/totp')),
          );
        }
      }
      // Odoo re-renders `/web/login` with the reason in an alert when the
      // credentials themselves were refused. Anything else at this point is a
      // login page this code does not understand, and belongs on the WebView
      // fallback rather than being shown to the user as a bad password.
      final reason = _extractError(submitted.body);
      if (reason != null) throw TotpCredentialsRejected(reason);
      throw const TotpFlowUnsupported('login POST did not redirect');
    }

    final target = _resolve(submitted.location!, submitted.uri);

    // No 2FA after all — `_get_login_redirect_url` sends a fully logged-in user
    // straight to the web client. Nothing was skipped: the challenge is simply
    // not configured for this account.
    if (!target.path.contains('/login')) {
      throw TotpNotRequired(cookie);
    }

    if (!target.path.contains('/totp')) {
      throw const TotpFlowUnsupported('unrecognised post-login redirect');
    }

    final challengePage = await _follow(_Verb.get, target, cookie: cookie);
    final challengeCsrf = _extractCsrf(challengePage.body);
    if (challengeCsrf == null || !_hasTotpField(challengePage.body)) {
      throw const TotpFlowUnsupported('TOTP form did not expose a CSRF token');
    }

    return TotpChallenge(
      sessionId: challengePage.sessionId ?? cookie,
      csrfToken: challengeCsrf,
      url: challengePage.uri,
    );
  }

  /// Answers the challenge and returns the finalized session id.
  ///
  /// `Session.finalize` flags the session for rotation, so the authenticated
  /// cookie arrives on this very response and differs from the one the
  /// challenge was issued against.
  Future<String> submitCode({
    required TotpChallenge challenge,
    required String code,
  }) async {
    final response = await _send(
      _Verb.post,
      challenge.url,
      cookie: challenge.sessionId,
      // `remember` is deliberately omitted. Sending it would enrol this device
      // as trusted, letting a later login skip the challenge entirely.
      form: {'csrf_token': challenge.csrfToken, 'totp_token': code},
    );

    final sessionId = response.sessionId ?? challenge.sessionId;

    // A re-rendered form rather than a redirect means the code was refused.
    if (response.location == null) {
      throw TotpCodeRejected(
        _extractError(response.body) ??
            'Invalid code or login failed. Please try again.',
      );
    }

    final target = _resolve(response.location!, response.uri);
    if (target.path.contains('/login') || target.path.contains('/totp')) {
      throw const TotpCodeRejected(
        'Invalid code or login failed. Please try again.',
      );
    }

    return sessionId;
  }

  // ---------------------------------------------------------------------------
  // Transport
  // ---------------------------------------------------------------------------

  Future<_Hop> _follow(
    _Verb verb,
    Uri uri, {
    String? cookie,
    Map<String, String>? form,
    int maxRedirects = 5,
  }) async {
    var current = uri;
    var session = cookie;
    var method = verb;
    Map<String, String>? body = form;

    for (var hop = 0; hop <= maxRedirects; hop++) {
      final response = await _send(
        method,
        current,
        cookie: session,
        form: body,
      );
      session = response.sessionId ?? session;

      if (response.location == null) return response.withSession(session);

      current = _resolve(response.location!, current);
      // Only the first hop carries the form; a redirected request is a GET.
      method = _Verb.get;
      body = null;
    }

    throw const TotpFlowUnsupported('too many redirects');
  }

  Future<_Hop> _send(
    _Verb verb,
    Uri uri, {
    String? cookie,
    Map<String, String>? form,
  }) async {
    final request = verb == _Verb.get
        ? await _http.getUrl(uri)
        : await _http.postUrl(uri);

    // Redirects are followed by hand so the session cookie survives each hop
    // and so success can be read off the `Location` header without pulling down
    // the whole web client.
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
    request.headers.set(
      HttpHeaders.acceptHeader,
      'text/html,application/xhtml+xml,*/*',
    );
    if (cookie != null && cookie.isNotEmpty) {
      request.headers.set(HttpHeaders.cookieHeader, 'session_id=$cookie');
    }

    if (form != null) {
      final encoded = utf8.encode(
        form.entries
            .map(
              (e) =>
                  '${Uri.encodeQueryComponent(e.key)}='
                  '${Uri.encodeQueryComponent(e.value)}',
            )
            .join('&'),
      );
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      request.contentLength = encoded.length;
      request.add(encoded);
    }

    final response = await request.close().timeout(_timeout);
    final bytes = await response
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk))
        .timeout(_timeout);

    // The last non-empty `session_id` wins, which is the rotated cookie on a
    // response that both clears and reissues one.
    String? session;
    for (final c in response.cookies) {
      if (c.name == 'session_id' && c.value.isNotEmpty) session = c.value;
    }

    return _Hop(
      uri: uri,
      body: utf8.decode(bytes, allowMalformed: true),
      sessionId: session,
      location: _isRedirect(response.statusCode)
          ? response.headers.value(HttpHeaders.locationHeader)
          : null,
    );
  }

  static bool _isRedirect(int status) =>
      status == 301 ||
      status == 302 ||
      status == 303 ||
      status == 307 ||
      status == 308;

  /// Keeps this server's own origin rather than whatever host the redirect
  /// names, so a reverse proxy advertising an internal hostname cannot send the
  /// flow somewhere unreachable mid-handshake.
  Uri _resolve(String location, Uri from) {
    final resolved = from.resolve(location);
    return _base.replace(
      path: _path(resolved.path),
      query: resolved.hasQuery ? resolved.query : null,
    );
  }

  /// Re-applies the base URL's path prefix for deployments served under a
  /// sub-path, where Odoo still emits root-relative redirects.
  String _path(String path) {
    final prefix = _base.path;
    if (prefix.isEmpty || prefix == '/') return path;
    if (path.startsWith('$prefix/') || path == prefix) return path;
    return '$prefix$path';
  }

  static bool _hasTotpField(String html) =>
      html.contains('totp_token') || html.contains('one-time-code');

  static bool _isDatabaseManager(String path) =>
      path.contains('/web/database/selector') ||
      path.contains('/web/database/manager');

  static Uri _normalizeBase(String serverUrl) {
    var url = serverUrl.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return Uri.parse(url);
  }

  // ---------------------------------------------------------------------------
  // Parsing
  // ---------------------------------------------------------------------------

  static String? _extractCsrf(String html) {
    for (final match in RegExp(
      r'<input[^>]*>',
      caseSensitive: false,
    ).allMatches(html)) {
      final tag = match.group(0)!;
      if (!tag.contains('csrf_token')) continue;
      final value = RegExp(
        r'''value\s*=\s*["']([^"']+)["']''',
        caseSensitive: false,
      ).firstMatch(tag);
      if (value != null) return value.group(1);
    }
    return null;
  }

  /// Odoo renders the reason for a refused code into an `alert-danger` block on
  /// the re-rendered form, which is more useful than a generic failure.
  static String? _extractError(String html) {
    final match =
        RegExp(
          r'''class\s*=\s*["'][^"']*alert-danger[^"']*["'][^>]*>([\s\S]{0,400}?)</''',
          caseSensitive: false,
        ).firstMatch(html) ??
        RegExp(
          r'''class\s*=\s*["'][^"']*o_login_error[^"']*["'][^>]*>([\s\S]{0,400}?)</''',
          caseSensitive: false,
        ).firstMatch(html);
    if (match == null) return null;

    final text = match
        .group(1)!
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&#39;', "'")
        .replaceAll('&quot;', '"')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return text.isEmpty ? null : text;
  }
}

enum _Verb { get, post }

class _Hop {
  const _Hop({
    required this.uri,
    required this.body,
    required this.sessionId,
    required this.location,
  });

  final Uri uri;
  final String body;
  final String? sessionId;
  final String? location;

  _Hop withSession(String? session) =>
      _Hop(uri: uri, body: body, sessionId: session, location: location);
}

/// Everything needed to answer an open two-factor challenge.
class TotpChallenge {
  const TotpChallenge({
    required this.sessionId,
    required this.csrfToken,
    required this.url,
  });

  /// Partial session the challenge was issued against; the CSRF token is bound
  /// to it, so the two must always be sent together.
  final String sessionId;
  final String csrfToken;
  final Uri url;
}

/// The handshake could not be driven over plain HTTP — the caller should fall
/// back to the hidden WebView rather than block the login.
class TotpFlowUnsupported implements Exception {
  const TotpFlowUnsupported(this.reason);
  final String reason;
  @override
  String toString() => 'TotpFlowUnsupported: $reason';
}

/// Odoo refused the username/password before any code was asked for.
class TotpCredentialsRejected implements Exception {
  const TotpCredentialsRejected(this.message);
  final String message;
  @override
  String toString() => message;
}

/// This account has no second factor; [sessionId] is already authenticated.
class TotpNotRequired implements Exception {
  const TotpNotRequired(this.sessionId);
  final String sessionId;
  @override
  String toString() => 'TotpNotRequired';
}

/// The submitted code was rejected by the server.
class TotpCodeRejected implements Exception {
  const TotpCodeRejected(this.message);
  final String message;
  @override
  String toString() => message;
}
