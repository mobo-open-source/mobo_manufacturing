import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/auth_service.dart';
import 'package:mobo_manufacturing_app/shared/utils/database_expiry.dart';

/// `AuthService.authenticateOdoo` refuses an expired database right after the
/// login is accepted — before the portal, module, group and company checks, so
/// nothing else is asked of (or saved for) a database the user cannot use.
///
/// Both ways in are covered: a password login (`/web/session/authenticate`,
/// whose answer drops `expiration_date`, so it is read with one more
/// `get_session_info`) and a login that already holds a session, as the code
/// screen does after 2FA (the date is in the session info it fetched).
void main() {
  late _FakeOdoo odoo;
  final auth = AuthService();

  setUp(() async => odoo = await _FakeOdoo.start());
  tearDown(() async => odoo.stop());

  Future<dynamic> withSession() => auth.authenticateOdoo(
    url: odoo.url,
    database: 'demo',
    username: 'mrp@example.com',
    password: '',
    sessionId: 'good',
  );

  Future<dynamic> withPassword() => auth.authenticateOdoo(
    url: odoo.url,
    database: 'demo',
    username: 'mrp@example.com',
    password: 'secret',
  );

  final expiredThing = throwsA(isA<DatabaseExpiredException>());

  group('with a session already open (after the code screen)', () {
    test(
      'an expired date refuses the login, with nothing else asked',
      () async {
        odoo.expirationDate = '2020-01-01 00:00:00';

        await expectLater(withSession(), expiredThing);

        expect(odoo.sessionInfoRequests, 1);
        expect(odoo.calls, isEmpty);
      },
    );

    test('a date still ahead lets the login through', () async {
      odoo.expirationDate = '2999-01-01 00:00:00';

      final session = await withSession();

      expect(session, isNotNull);
      expect(session.userId, 2);
    });

    test('Community, which sends no date, lets the login through', () async {
      final session = await withSession();

      expect(session, isNotNull);
    });

    test('a false date lets the login through', () async {
      odoo.expirationDate = false;

      expect(await withSession(), isNotNull);
    });
  });

  group('with a password', () {
    test(
      'an expired date refuses the login, with nothing else asked',
      () async {
        odoo.expirationDate = '2020-01-01 00:00:00';

        await expectLater(withPassword(), expiredThing);

        // One extra request, to read the date `authenticate` drops.
        expect(odoo.sessionInfoRequests, 1);
        expect(odoo.calls, isEmpty);
      },
    );

    test('a date still ahead lets the login through', () async {
      odoo.expirationDate = '2999-01-01 00:00:00';

      final session = await withPassword();

      expect(session, isNotNull);
      expect(session.userId, 2);
    });

    test('Community lets the login through', () async {
      expect(await withPassword(), isNotNull);
    });

    test('an unreadable date lets the login through', () async {
      odoo.sessionInfoFails = true;

      expect(await withPassword(), isNotNull);
    });

    test(
      'falls back to the stored parameter when session info fails',
      () async {
        odoo.sessionInfoFails = true;
        odoo.parameterValue = '2020-01-01 00:00:00';

        await expectLater(withPassword(), expiredThing);

        expect(odoo.calls.map((c) => '${c['model']}.${c['method']}'), [
          'ir.config_parameter.get_param',
        ]);
      },
    );

    test('a second factor is still reported as such, not as expiry', () async {
      odoo.mfaAccount = true;
      odoo.expirationDate = '2020-01-01 00:00:00';

      await expectLater(
        withPassword(),
        throwsA(predicate<Object>(isTwoFactorRequiredError)),
      );
    });
  });
}

/// Stand-in for the Odoo endpoints `authenticateOdoo` touches.
class _FakeOdoo {
  _FakeOdoo(this._server);

  final HttpServer _server;

  /// The `call_kw` requests, i.e. everything asked after the login itself.
  final calls = <Map<String, dynamic>>[];
  int sessionInfoRequests = 0;

  /// `expiration_date` in the session info; null leaves the key out
  /// (Community).
  Object? expirationDate;
  bool sessionInfoFails = false;
  Object? parameterValue = false;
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
    'is_internal_user': true,
    'user_context': {'lang': 'en_US', 'tz': 'UTC', 'uid': 2},
    'db': 'demo',
    'server_version': '18.0',
    'server_version_info': [18, 0, 0, 'final', 0, ''],
    'name': 'MRP User',
    'username': 'mrp@example.com',
    'partner_id': 7,
    'user_companies': {
      'current_company': 1,
      'allowed_companies': {
        '1': {'id': 1, 'name': 'Main'},
      },
    },
    if (expirationDate != null) 'expiration_date': expirationDate,
  };

  Future<void> _handle(HttpRequest request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    final params = (body['params'] ?? {}) as Map;
    final path = request.uri.path;
    final cookie = request.headers.value(HttpHeaders.cookieHeader);

    Object? result;
    Object? error;

    if (path == '/web/session/authenticate') {
      // `authenticate` answers without the expiry date (odoo_rpc keeps only
      // the keys it knows) and hands out the session in a cookie.
      request.response.headers.add(
        HttpHeaders.setCookieHeader,
        'session_id=good; Path=/',
      );
      result = mfaAccount
          ? {'uid': null}
          : (_sessionInfo..remove('expiration_date'));
    } else if (cookie != 'session_id=good') {
      error = {'code': 100, 'message': 'Odoo Session Expired'};
    } else if (path == '/web/session/get_session_info') {
      sessionInfoRequests++;
      if (sessionInfoFails) {
        error = {'code': 200, 'message': 'Odoo Server Error'};
      } else {
        result = _sessionInfo;
      }
    } else if (path == '/web/dataset/call_kw') {
      calls.add(Map<String, dynamic>.from(params));
      switch ('${params['model']}.${params['method']}') {
        case 'ir.config_parameter.get_param':
          result = parameterValue;
        case 'ir.module.module.search_count':
          result = 1;
        case 'res.users.read':
          final fields = (params['args'] as List)[1] as List;
          result = [
            {
              'id': 2,
              if (fields.contains('company_id')) 'company_id': [1, 'Main'],
              if (fields.contains('company_ids')) 'company_ids': [1],
              if (fields.contains('share')) 'share': false,
            },
          ];
        case 'res.users.has_group':
          result = true;
        default:
          error = {'code': 0, 'message': 'Unexpected ${params['model']}'};
      }
    }

    request.response
      ..headers.contentType = ContentType.json
      ..write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': body['id'],
          if (error != null) 'error': error else 'result': result,
        }),
      );
    await request.response.close();
  }
}
