import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/auth_service.dart';

/// Drives `AuthService.authenticateOdoo` against a stub shaped like the real
/// `/web/session/get_session_info` and `/web/dataset/call_kw` of Odoo 17-20.
///
/// Verified against the sources: `session_info()` in
/// `addons/web/models/ir_http.py` carries `uid`, `username`, `name`,
/// `partner_id`, `server_version`, `is_internal_user` and
/// `user_context.{lang,tz}` on all four versions (and no top-level `lang`/`tz`),
/// and `res.users.has_group` is model-style on 17 but per-record from 18.
void main() {
  late _FakeOdoo odoo;
  final auth = AuthService();

  setUp(() async => odoo = await _FakeOdoo.start());
  tearDown(() async => odoo.stop());

  Future<dynamic> reuseSession({String sessionId = 'good'}) =>
      auth.authenticateOdoo(
        url: odoo.url,
        database: 'demo',
        username: 'mrp@example.com',
        password: '',
        sessionId: sessionId,
      );

  for (final major in [17, 18, 19, 20]) {
    group('Odoo $major', () {
      test('reads language and timezone from user_context', () async {
        odoo.major = major;
        final session = await reuseSession();

        expect(session, isNotNull);
        expect(session.version, major);
        expect(session.userLogin, 'mrp@example.com');
        expect(session.userLang, 'fr_BE');
        expect(session.userTimezone, 'Europe/Brussels');
        expect(session.partnerId, 7);
        expect(session.companyId, 1);
        expect(session.allowedCompanyIds, [1, 2]);
      });

      test('falls back to UTC for a user without a timezone', () async {
        odoo.major = major;
        odoo.tz = false;
        final session = await reuseSession();

        expect(session.userTimezone, 'UTC');
      });

      test('calls has_group with the signature of that version', () async {
        odoo.major = major;
        await reuseSession();

        final groupCalls = odoo.calls
            .where((c) => c['method'] == 'has_group')
            .map((c) => c['args'] as List)
            .toList();

        expect(groupCalls, isNotEmpty);
        for (final args in groupCalls) {
          // 17: @api.model has_group(group_ext_id). 18+: per record, so the
          // user id is the first positional argument.
          expect(args, major >= 18 ? [2, args.last] : [args.last]);
        }
        expect(
          groupCalls.map((a) => a.last),
          containsAll(['base.group_system', 'mrp.group_mrp_user']),
        );
      });
    });
  }

  test('a dead session cookie is reported as expired, not as a cast error', () {
    expect(
      reuseSession(sessionId: 'dead'),
      throwsA(
        predicate<Object>((e) {
          final text = e.toString().toLowerCase();
          // The login bloc treats "null" in a message as a 2FA challenge.
          return text.contains('session expired') && !text.contains('null');
        }),
      ),
    );
  });

  test('refuses a portal user flagged by session_info', () async {
    odoo.internalUser = false;

    await expectLater(reuseSession(), throwsA(predicate(_isPortalError)));
  });

  test(
    'an account with a second factor is reported as such on every version',
    () async {
      // `/web/session/authenticate` answers {"uid": null} for MFA accounts on
      // 17, 18, 19 and 20 (web/controllers/session.py).
      odoo.mfaAccount = true;

      await expectLater(
        auth.authenticateOdoo(
          url: odoo.url,
          database: 'demo',
          username: 'mrp@example.com',
          password: 'secret',
        ),
        throwsA(predicate<Object>(isTwoFactorRequiredError)),
      );
    },
  );
}

bool _isPortalError(Object e) => e.toString().contains('PORTAL_USER');

/// Stand-in for the Odoo endpoints `authenticateOdoo` touches.
class _FakeOdoo {
  _FakeOdoo(this._server);

  final HttpServer _server;
  final calls = <Map<String, dynamic>>[];

  int major = 18;
  Object tz = 'Europe/Brussels';
  bool internalUser = true;
  bool mfaAccount = false;

  String get url => 'http://127.0.0.1:${_server.port}';

  static Future<_FakeOdoo> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeOdoo(server);
    server.listen(fake._handle);
    return fake;
  }

  Future<void> stop() => _server.close(force: true);

  Map<String, dynamic> get _sessionInfo => {
    'uid': 2,
    'is_system': false,
    'is_admin': false,
    'is_public': false,
    'is_internal_user': internalUser,
    'user_context': {'lang': 'fr_BE', 'tz': tz, 'uid': 2},
    'db': 'demo',
    'server_version': '$major.0',
    'server_version_info': [major, 0, 0, 'final', 0, ''],
    'name': 'MRP User',
    'username': 'mrp@example.com',
    'partner_id': 7,
    'user_companies': {
      'current_company': 1,
      'allowed_companies': {
        '1': {'id': 1, 'name': 'Main'},
        '2': {'id': 2, 'name': 'Branch'},
      },
    },
  };

  Future<void> _handle(HttpRequest request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    final params = (body['params'] ?? {}) as Map;
    final path = request.uri.path;
    final cookie = request.headers.value(HttpHeaders.cookieHeader);

    Object? result;
    Object? error;

    if (path == '/web/session/authenticate') {
      result = mfaAccount ? {'uid': null} : _sessionInfo;
    } else if (cookie != 'session_id=good') {
      // Both routes are `auth='user'`: an unusable cookie is code 100.
      error = {'code': 100, 'message': 'Odoo Session Expired'};
    } else if (path == '/web/session/get_session_info') {
      result = _sessionInfo;
    } else if (path == '/web/dataset/call_kw') {
      calls.add(Map<String, dynamic>.from(params));
      switch ('${params['model']}.${params['method']}') {
        case 'ir.module.module.search_count':
          result = 1;
        case 'res.users.read':
          final fields = (params['args'] as List)[1] as List;
          result = [
            {
              'id': 2,
              if (fields.contains('company_id')) 'company_id': [1, 'Main'],
              if (fields.contains('company_ids')) 'company_ids': [1, 2],
              if (fields.contains('share')) 'share': false,
            },
          ];
        case 'res.users.has_group':
          result = true;
        default:
          error = {'code': 0, 'message': 'Unexpected ${params['model']}'};
      }
    }

    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': body['id'],
        if (error != null) 'error': error else 'result': result,
      }),
    );
    await request.response.close();
  }
}
