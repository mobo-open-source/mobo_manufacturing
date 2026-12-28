// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/storage_service.dart';
import 'package:mobo_manufacturing_app/core/company/session/company_session_manager.dart';
import 'package:mobo_manufacturing_app/core/security/session_store.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Odoo 19 and 20 rotate the `session_id` of a live session every three hours
/// (`SESSION_ROTATION_INTERVAL` in `odoo/http.py` on 19, `odoo/http/session.py`
/// on 20; `Session.rotate(soft=True)`) and stop honouring the old id two
/// minutes later (`SESSION_DELETION_TIMER`). The rotated id arrives as a
/// `Set-Cookie` on an ordinary response, so the id kept in local storage has
/// to follow it. 17 and 18 never rotate.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const url = 'http://odoo.test';
  late _Server server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'loggedInAccounts': jsonEncode([
        {
          'url': url,
          'database': 'demo',
          'userLogin': 'mrp@example.com',
          'sessionId': 'old-sid',
        },
        {
          'url': url,
          'database': 'other',
          'userLogin': 'mrp@example.com',
          'sessionId': 'other-sid',
        },
      ]),
    });
    await CompanySessionManager.clearSessionCache();
    server = _Server();
  });

  /// Runs [body] with every [http.Client] created inside it — including the
  /// ones `OdooClient` builds — answered by [server].
  Future<T> online<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => MockClient(server.handle));

  Future<void> login({int major = 20}) =>
      CompanySessionManager.loginFromBrowserSession(
        sessionId: 'old-sid',
        url: url,
        database: 'demo',
        sessionInfo: _sessionInfo(major),
      );

  Future<dynamic> readUser() => CompanySessionManager.safeCallKwWithoutCompany({
    'model': 'res.users',
    'method': 'read',
    'args': [
      [2],
      ['id'],
    ],
    'kwargs': {},
  });

  Future<String> storedSid() => SessionStore.current();

  Future<List<Map<String, dynamic>>> storedAccounts() =>
      StorageService().getAccounts();

  test('follows the rotated session id into local storage', () async {
    await online(() async {
      await login();
      server.setCookie = _setCookie('new-sid');

      await readUser();

      expect(server.cookies.last, 'session_id=old-sid');
      expect(await storedSid(), 'new-sid');

      // The saved account list keeps its order and only the active account
      // changes — switching back to it later must not use the dead id.
      final accounts = await storedAccounts();
      expect(accounts.map((a) => a['database']), ['demo', 'other']);
      expect(accounts.map((a) => a['sessionId']), ['new-sid', 'other-sid']);

      // The cached session and client carry on with the new id, and the
      // client is not thrown away for looking like another account.
      expect(
        (await CompanySessionManager.getCurrentSession())!.sessionId,
        'new-sid',
      );
      final client = await CompanySessionManager.getClientEnsured();
      await readUser();
      expect(server.cookies.last, 'session_id=new-sid');
      expect(
        identical(await CompanySessionManager.getClientEnsured(), client),
        isTrue,
      );
    });
  });

  test(
    'leaves the stored id alone when the server did not rotate it',
    () async {
      await online(() async {
        await login();

        await readUser();
        server.setCookie = _setCookie('old-sid');
        await readUser();

        expect(await storedSid(), 'old-sid');
        expect((await storedAccounts()).first['sessionId'], 'old-sid');
      });
    },
  );

  test('still keeps the rotated id when the call itself failed', () async {
    await online(() async {
      await login();
      server.setCookie = _setCookie('new-sid');
      server.error = {
        'code': 0,
        'message': 'Odoo Server Error',
        'data': {'message': 'You can only enter positive quantities.'},
      };

      await expectLater(readUser(), throwsA(isA<OdooException>()));

      expect(await storedSid(), 'new-sid');
    });
  });

  test(
    'does not adopt the anonymous cookie sent with a dead session',
    () async {
      await online(() async {
        await login();
        // Odoo answers an expired session with code 100 and, because the
        // session is logged out and rotated, a Set-Cookie for an anonymous one.
        server.setCookie = _setCookie('anonymous-sid');
        server.error = {'code': 100, 'message': 'Odoo Session Expired'};

        await expectLater(
          readUser(),
          throwsA(isA<OdooSessionExpiredException>()),
        );

        expect(await storedSid(), 'old-sid');
      });
    },
  );

  test(
    'reads the account out of a real session_info on every version',
    () async {
      for (final major in [17, 18, 19, 20]) {
        await CompanySessionManager.clearSessionCache();
        await online(() async {
          await login(major: major);

          final session = (await CompanySessionManager.getCurrentSession())!;
          expect(session.version, major, reason: 'Odoo $major');
          expect(session.userLogin, 'mrp@example.com');
          expect(session.companyId, 1);
          expect(session.companyName, 'Main');
          expect(session.userTimezone, 'Europe/Brussels');
          expect(
            (await SharedPreferences.getInstance()).getInt('version'),
            major,
          );
        });
      }
    },
  );
}

String _setCookie(String sid) =>
    'session_id=$sid; Expires=Wed, 06 Oct 2027 10:00:00 GMT; '
    'Max-Age=604800; HttpOnly; Path=/';

/// `session_info` as returned by `/web/session/authenticate` (see
/// `session_info()` in `addons/web/models/ir_http.py`, identical for these
/// keys on 17-20): the login is `username`, the company only appears under
/// `user_companies`.
Map<String, dynamic> _sessionInfo(int major) => {
  'uid': 2,
  'is_system': false,
  'is_internal_user': true,
  'user_context': {'lang': 'en_US', 'tz': 'Europe/Brussels', 'uid': 2},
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
    },
  },
};

class _Server {
  /// `Set-Cookie` header to attach to the next responses.
  String? setCookie;

  /// JSON-RPC error to answer with instead of a result.
  Map<String, dynamic>? error;

  /// `Cookie` header of every request received, in order.
  final cookies = <String?>[];

  Future<http.Response> handle(http.Request request) async {
    cookies.add(request.headers['Cookie']);
    return http.Response(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        if (error != null)
          'error': error
        else
          'result': [
            {'id': 2},
          ],
      }),
      200,
      headers: {
        'content-type': 'application/json',
        if (setCookie != null) 'set-cookie': setCookie!,
      },
    );
  }
}
