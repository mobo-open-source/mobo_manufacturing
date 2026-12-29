// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/service/hive/models.dart';
import 'package:mobo_manufacturing_app/core/company/session/company_session_manager.dart';
import 'package:mobo_manufacturing_app/core/session/account_switcher.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A session Odoo has ended must stay ended in the app.
///
/// Odoo's Preferences → Devices → Log out deletes the device's session, and a
/// new `db_name` makes the server drop sessions of the old database. The app
/// used to answer the resulting failure by signing in again with the saved
/// password, so the browser was logged out and the app carried on.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const url = 'http://odoo.test';
  late Directory hiveDir;
  late _Server server;
  late int endedCalls;

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp('session_ended_');
    Hive.init(hiveDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(HiveProductAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(HiveWorkCenterAdapter());
    }
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(HiveBomAdapter());
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(HiveUserModelAdapter());
    }
  });

  tearDownAll(() async {
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  setUp(() async {
    // A password is saved, so a quiet re-login would be possible. It must not
    // happen.
    FlutterSecureStorage.setMockInitialValues({
      'odoo_pass_${url}_demo_mrp@example.com': 'secret',
    });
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
    endedCalls = 0;
    CompanySessionManager.onSessionEnded = () async => endedCalls++;
  });

  tearDown(() {
    CompanySessionManager.onSessionEnded = null;
  });

  Future<T> online<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => MockClient(server.handle));

  Future<void> login() => CompanySessionManager.loginFromBrowserSession(
    sessionId: 'old-sid',
    url: url,
    database: 'demo',
    sessionInfo: _sessionInfo,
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

  group('a call on a session the server ended', () {
    test('signs out, and never signs in again by password', () async {
      await online(() async {
        await login();
        server.callKw = _Answer.sessionExpired;
        server.sessionInfo = _Answer.sessionExpired;

        await expectLater(readUser(), throwsA(isA<SessionEndedException>()));

        expect(endedCalls, 1);
        expect(server.paths, isNot(contains('/web/session/authenticate')));
      });
    });

    test('a 404 page once db_name moved the server is an ended session', () {
      return online(() async {
        await login();
        server.callKw = _Answer.notFoundPage;
        server.sessionInfo = _Answer.notFoundPage;

        await expectLater(readUser(), throwsA(isA<SessionEndedException>()));
        expect(endedCalls, 1);
      });
    });

    test('concurrent failures ask the server once and sign out once', () {
      return online(() async {
        await login();
        server.callKw = _Answer.sessionExpired;
        server.sessionInfo = _Answer.sessionExpired;

        final calls = [readUser(), readUser(), readUser()];
        for (final call in calls) {
          await expectLater(call, throwsA(isA<SessionEndedException>()));
        }
        expect(endedCalls, 1);
      });
    });

    test('an account switch tries it without signing out', () {
      return online(() async {
        await login();
        server.callKw = _Answer.sessionExpired;
        server.sessionInfo = _Answer.sessionExpired;

        await expectLater(
          CompanySessionManager.withoutEndingSession(readUser),
          throwsA(isA<SessionEndedException>()),
        );
        expect(endedCalls, 0);
      });
    });
  });

  group('a call that only looked like an ended session', () {
    test('retries once when the session still holds', () {
      return online(() async {
        await login();
        server.callKw = _Answer.htmlOnce;

        expect(await readUser(), [
          {'id': 2},
        ]);
        expect(endedCalls, 0);
      });
    });

    test('an unreachable server keeps the session', () {
      return online(() async {
        await login();
        server.callKw = _Answer.sessionExpired;
        server.sessionInfo = _Answer.unreachable;

        await expectLater(readUser(), throwsA(isA<SocketException>()));
        expect(endedCalls, 0);
      });
    });

    test('an ordinary server error is not a session problem', () {
      return online(() async {
        await login();
        server.callKw = _Answer.serverError;

        await expectLater(readUser(), throwsA(isA<OdooException>()));
        expect(server.paths, isNot(contains('/web/session/get_session_info')));
        expect(endedCalls, 0);
      });
    });
  });

  group('verifySession, for the app coming back to the foreground', () {
    test('signs out when the session was ended', () {
      return online(() async {
        await login();
        server.sessionInfo = _Answer.sessionExpired;

        await CompanySessionManager.verifySession();
        expect(endedCalls, 1);
      });
    });

    test('does nothing while the session holds', () {
      return online(() async {
        await login();

        await CompanySessionManager.verifySession();
        expect(endedCalls, 0);
      });
    });

    test('does nothing when no one is signed in', () {
      return online(() async {
        await CompanySessionManager.verifySession();
        expect(server.paths, isEmpty);
        expect(endedCalls, 0);
      });
    });
  });

  group('logout ends the sessions in Odoo', () {
    test('the active one under the id Odoo rotated it to', () {
      return online(() async {
        await login();
        server.setCookie = 'session_id=new-sid; HttpOnly; Path=/';
        await readUser();
        server.setCookie = null;

        await AccountSwitcher.signOut(keepOtherAccounts: true);
        await pumpEventQueue();

        expect(server.destroyed, ['session_id=new-sid']);
      });
    });

    test('and the saved accounts the Logout button forgets', () {
      return online(() async {
        await login();

        await AccountSwitcher.signOut();
        await pumpEventQueue();

        expect(
          server.destroyed,
          unorderedEquals(['session_id=old-sid', 'session_id=other-sid']),
        );
      });
    });

    test('not when the server already ended the active one', () {
      return online(() async {
        await login();

        await AccountSwitcher.signOut(
          keepOtherAccounts: true,
          endServerSession: false,
        );
        await pumpEventQueue();

        expect(server.destroyed, isEmpty);
      });
    });
  });
}

enum _Answer {
  ok,
  sessionExpired,
  notFoundPage,
  htmlOnce,
  serverError,
  unreachable,
}

class _Server {
  _Answer callKw = _Answer.ok;
  _Answer sessionInfo = _Answer.ok;

  /// `Set-Cookie` header to attach to `call_kw` answers.
  String? setCookie;

  final paths = <String>[];

  /// `Cookie` header of every `/web/session/destroy` request.
  final destroyed = <String?>[];

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    paths.add(path);
    if (path == '/web/session/destroy') {
      destroyed.add(request.headers['Cookie']);
      return _json({'result': null});
    }
    if (path == '/web/session/get_session_info') {
      return _answer(sessionInfo, {'uid': 2, 'db': 'demo'});
    }
    if (path.startsWith('/web/dataset/call_kw')) {
      final answer = callKw;
      if (answer == _Answer.htmlOnce) callKw = _Answer.ok;
      return _answer(answer, [
        {'id': 2},
      ], setCookie: setCookie);
    }
    return http.Response('not found', 404);
  }

  Future<http.Response> _answer(
    _Answer answer,
    Object result, {
    String? setCookie,
  }) async {
    switch (answer) {
      case _Answer.ok:
        return _json({'result': result}, setCookie: setCookie);
      case _Answer.sessionExpired:
        return _json({
          'error': {'code': 100, 'message': 'Odoo Session Expired'},
        }, setCookie: 'session_id=anonymous-sid; HttpOnly; Path=/');
      case _Answer.notFoundPage:
        return http.Response(
          '<html><body>404 Not Found</body></html>',
          404,
          headers: {'content-type': 'text/html'},
        );
      case _Answer.htmlOnce:
        return http.Response(
          '<html><body>Login</body></html>',
          200,
          headers: {'content-type': 'text/html'},
        );
      case _Answer.serverError:
        return _json({
          'error': {
            'code': 200,
            'message': 'Odoo Server Error',
            'data': {'message': 'You can only enter positive quantities.'},
          },
        });
      case _Answer.unreachable:
        throw const SocketException('Connection refused');
    }
  }

  http.Response _json(Map<String, dynamic> body, {String? setCookie}) =>
      http.Response(
        jsonEncode({'jsonrpc': '2.0', 'id': 1, ...body}),
        200,
        headers: {
          'content-type': 'application/json',
          if (setCookie != null) 'set-cookie': setCookie,
        },
      );
}

/// `session_info` from `/web/session/authenticate`, as in
/// `session_rotation_test.dart`.
const Map<String, dynamic> _sessionInfo = {
  'uid': 2,
  'is_system': false,
  'is_internal_user': true,
  'name': 'MRP User',
  'username': 'mrp@example.com',
  'partner_id': 3,
  'db': 'demo',
  'server_version': '20.0',
  'server_version_info': [20, 0, 0, 'final', 0, ''],
  'user_context': {'lang': 'en_US', 'tz': 'Europe/Brussels'},
  'user_companies': {
    'current_company': 1,
    'allowed_companies': {
      '1': {'id': 1, 'name': 'Main'},
    },
  },
};
