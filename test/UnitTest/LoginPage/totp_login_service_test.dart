import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/totp_login_service.dart';

/// Exercises the HTTP two-factor flow against a stub that mirrors what a real
/// Odoo server sends: the `ensure_db()` self-redirect, the session-bound CSRF
/// token, the 303 to `/web/login/totp`, and the cookie rotation that
/// `Session.finalize` triggers when a code is accepted.
void main() {
  late _FakeOdoo odoo;
  late TotpLoginService service;

  setUp(() async {
    odoo = await _FakeOdoo.start();
    service = TotpLoginService(serverUrl: odoo.url, database: 'demo');
  });

  tearDown(() async {
    service.close();
    await odoo.stop();
  });

  test('opens the challenge and returns the finalized session', () async {
    final challenge = await service.beginChallenge(
      username: 'user@example.com',
      password: 'right',
    );

    expect(challenge.csrfToken, isNotEmpty);
    expect(challenge.url.path, '/web/login/totp');
    // The challenge must be answered against the pre-session the token is
    // bound to, not the cookie handed out before the credentials were posted.
    expect(challenge.sessionId, 'pre-session');

    final session = await service.submitCode(
      challenge: challenge,
      code: '123456',
    );

    // `finalize` rotates the session, so the authenticated cookie is a new one.
    expect(session, 'authenticated-session');
    expect(odoo.trustedDeviceRequested, isFalse);
  });

  test('surfaces a refused code instead of failing generically', () async {
    final challenge = await service.beginChallenge(
      username: 'user@example.com',
      password: 'right',
    );

    await expectLater(
      service.submitCode(challenge: challenge, code: '000000'),
      throwsA(
        isA<TotpCodeRejected>().having(
          (e) => e.message,
          'message',
          contains('Verification failed'),
        ),
      ),
    );
  });

  test('reports refused credentials rather than falling back', () async {
    await expectLater(
      service.beginChallenge(username: 'user@example.com', password: 'wrong'),
      throwsA(
        isA<TotpCredentialsRejected>().having(
          (e) => e.message,
          'message',
          'Wrong login/password',
        ),
      ),
    );
  });

  test('reports an account that has no second factor', () async {
    await expectLater(
      service.beginChallenge(username: 'no2fa@example.com', password: 'right'),
      throwsA(
        isA<TotpNotRequired>().having(
          (e) => e.sessionId,
          'sessionId',
          'pre-session',
        ),
      ),
    );
  });

  test(
    'asks for the WebView fallback on a login page it cannot drive',
    () async {
      odoo.serveUnknownLoginPage = true;

      await expectLater(
        service.beginChallenge(username: 'user@example.com', password: 'right'),
        throwsA(isA<TotpFlowUnsupported>()),
      );
    },
  );
}

/// Minimal stand-in for the handful of Odoo endpoints the flow touches.
class _FakeOdoo {
  _FakeOdoo(this._server);

  final HttpServer _server;
  bool serveUnknownLoginPage = false;
  bool trustedDeviceRequested = false;

  String get url => 'http://127.0.0.1:${_server.port}';

  static Future<_FakeOdoo> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeOdoo(server);
    server.listen(fake._handle);
    return fake;
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    final sessionCookies = request.cookies.where((c) => c.name == 'session_id');
    final cookie = sessionCookies.isEmpty ? null : sessionCookies.first.value;

    if (path == '/web/login' && request.method == 'GET') {
      // `ensure_db()` bounces a cookieless request back to itself purely to
      // plant the session cookie.
      if (cookie == null) {
        request.response
          ..statusCode = HttpStatus.found
          ..cookies.add(Cookie('session_id', 'anonymous-session'))
          ..headers.set(HttpHeaders.locationHeader, request.uri.toString());
        return request.response.close();
      }
      return _html(
        request,
        serveUnknownLoginPage
            ? '<html><body><p>Sign in with your provider</p></body></html>'
            : _loginForm,
      );
    }

    if (path == '/web/login' && request.method == 'POST') {
      final form = await _form(request);
      if (form['csrf_token'] != _csrf) {
        return _html(request, _loginForm, status: HttpStatus.badRequest);
      }
      if (form['password'] != 'right') {
        return _html(request, _loginFormWithError);
      }
      request.response.cookies.add(Cookie('session_id', 'pre-session'));
      return _redirect(
        request,
        form['login'] == 'no2fa@example.com' ? '/odoo' : '/web/login/totp',
      );
    }

    if (path == '/web/login/totp' && request.method == 'GET') {
      return _html(request, _totpForm);
    }

    if (path == '/web/login/totp' && request.method == 'POST') {
      final form = await _form(request);
      trustedDeviceRequested = form.containsKey('remember');
      if (form['csrf_token'] != _csrf || form['totp_token'] != '123456') {
        return _html(request, _totpFormWithError);
      }
      // `Session.finalize` marks the session for rotation.
      request.response.cookies.add(
        Cookie('session_id', 'authenticated-session'),
      );
      return _redirect(request, '/odoo');
    }

    request.response.statusCode = HttpStatus.notFound;
    return request.response.close();
  }

  Future<Map<String, String>> _form(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    return Uri.splitQueryString(body);
  }

  Future<void> _html(
    HttpRequest request,
    String body, {
    int status = HttpStatus.ok,
  }) {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..write(body);
    return request.response.close();
  }

  Future<void> _redirect(HttpRequest request, String location) {
    request.response
      ..statusCode = HttpStatus.seeOther
      ..headers.set(HttpHeaders.locationHeader, location);
    return request.response.close();
  }

  static const _csrf = 'abc123o1820931136';

  static const _loginForm =
      '''
<html><body><form action="/web/login" method="post">
<input type="hidden" name="csrf_token" value="$_csrf"/>
<input type="text" name="db" value="demo"/>
<input type="text" name="login"/>
<input type="password" name="password"/>
</form></body></html>''';

  static const _loginFormWithError =
      '''
<html><body><form action="/web/login" method="post">
<input type="hidden" name="csrf_token" value="$_csrf"/>
<p class="alert alert-danger" role="alert">
    Wrong login/password
</p>
</form></body></html>''';

  static const _totpForm =
      '''
<html><body><form method="POST" action="">
<input type="hidden" name="csrf_token" value="$_csrf"/>
<input id="totp_token" name="totp_token" inputmode="numeric"/>
<input type="checkbox" name="remember" id="switch-remember" value="1"/>
</form></body></html>''';

  static const _totpFormWithError =
      '''
<html><body><form method="POST" action="">
<input type="hidden" name="csrf_token" value="$_csrf"/>
<input id="totp_token" name="totp_token" inputmode="numeric"/>
<p class="alert alert-danger" role="alert">
    Verification failed, please double-check the 6-digit code
</p>
</form></body></html>''';
}
