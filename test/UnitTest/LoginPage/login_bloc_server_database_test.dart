import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/bloc/login/login_bloc.dart';
import 'package:mobo_manufacturing_app/LoginPage/bloc/login/login_event.dart';
import 'package:mobo_manufacturing_app/LoginPage/bloc/login/login_state.dart';
import 'package:mobo_manufacturing_app/LoginPage/models/session_model.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/auth_service.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/network_service.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/storage_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/session_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockNetwork extends Mock implements NetworkService {}

class _MockAuth extends Mock implements AuthService {}

class _MockStorage extends Mock implements StorageService {}

class _MockSession extends Mock implements SessionService {}

/// A server that hides its database list but picks its own database is
/// signed into once: the login-form session that names the database is the
/// app's session, so Odoo's Devices list shows the phone once.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeOdooServer server;
  late _MockSession session;

  setUpAll(() {
    // The test binding blocks real sockets; the fake server needs loopback.
    HttpOverrides.global = null;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    server = await _FakeOdooServer.start();
    session = _MockSession();
    when(
      () => session.login(
        serverUrl: any(named: 'serverUrl'),
        database: any(named: 'database'),
        userLogin: any(named: 'userLogin'),
        password: any(named: 'password'),
        sessionId: any(named: 'sessionId'),
      ),
    ).thenAnswer((_) async => true);
    when(() => session.getSession()).thenAnswer(
      (_) async => SessionModel(
        sessionId: _FakeOdooServer.formSession,
        userName: 'Maker',
        userLogin: 'mrp@example.com',
        userId: 2,
      ),
    );
  });

  tearDown(() => server.close());

  LoginBloc build() =>
      LoginBloc(_MockNetwork(), _MockAuth(), _MockStorage(), session);

  Future<LoginState> submit({String password = 'pw'}) async {
    final bloc = build();
    bloc.add(
      LoginSubmitted(
        url: server.url,
        protocol: 'http://',
        database: '',
        username: 'mrp@example.com',
        password: password,
        serverPicksDatabase: true,
      ),
    );
    final settled = await bloc.stream.firstWhere(
      (s) => s is LoginSuccess || s is LoginTotpRequired || !s.loading,
    );
    await bloc.close();
    return settled;
  }

  test('signs in once and hands the login-form session over', () async {
    final state = await submit();

    expect(state, isA<LoginSuccess>());
    expect(server.requests.where((r) => r == 'POST /web/login'), hasLength(1));
    expect(server.paths, isNot(contains('/web/session/authenticate')));
    expect(server.paths, isNot(contains('/web/session/destroy')));

    final login = verify(
      () => session.login(
        serverUrl: any(named: 'serverUrl'),
        database: captureAny(named: 'database'),
        userLogin: any(named: 'userLogin'),
        password: any(named: 'password'),
        sessionId: captureAny(named: 'sessionId'),
      ),
    )..called(1);
    expect(login.captured, ['picked_db', _FakeOdooServer.formSession]);

    final account = (await StorageService().getAccounts()).single;
    expect(account['database'], 'picked_db');
    expect(account['sessionId'], _FakeOdooServer.formSession);
  });

  test(
    'the handed-over session is accepted without signing in again',
    () async {
      await submit();
      final requestsBefore = server.requests.length;

      final adopted = await AuthService().authenticateOdoo(
        url: server.url,
        database: 'picked_db',
        username: 'mrp@example.com',
        password: 'pw',
        sessionId: _FakeOdooServer.formSession,
      );

      expect(adopted, isNotNull);
      expect(adopted!.sessionId, _FakeOdooServer.formSession);
      expect(adopted.userId, 2);
      expect(server.requests.length, greaterThan(requestsBefore));
      expect(server.paths, isNot(contains('/web/session/authenticate')));
      expect(server.paths, isNot(contains('/web/session/destroy')));
    },
  );

  test('shows the reason Odoo gives for refusing the sign-in', () async {
    final state = await submit(password: 'wrong');

    expect(
      state.error,
      'Incorrect email or password. Please check your login credentials.',
    );
    verifyNever(
      () => session.login(
        serverUrl: any(named: 'serverUrl'),
        database: any(named: 'database'),
        userLogin: any(named: 'userLogin'),
        password: any(named: 'password'),
        sessionId: any(named: 'sessionId'),
      ),
    );
  });

  test(
    'an account with two-factor authentication goes to its code page',
    () async {
      server.twoFactor = true;

      final state = await submit();

      expect(state, isA<LoginTotpRequired>());
      expect(server.paths, isNot(contains('/web/session/authenticate')));
    },
  );
}

/// An Odoo server with `list_db = False` that picks the database `picked_db`
/// itself.
class _FakeOdooServer {
  _FakeOdooServer._(this._server);

  static const pageSession = 'page-sid';
  static const formSession = 'form-sid';

  final HttpServer _server;

  /// Whether the account asks for a two-factor code after its password.
  bool twoFactor = false;

  /// Path of every request received, in order.
  final paths = <String>[];

  /// Method and path of every request received, in order.
  final requests = <String>[];

  bool _signedIn = false;

  String get url => 'http://${_server.address.host}:${_server.port}';

  static Future<_FakeOdooServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeOdooServer._(server);
    server.listen(fake._handle);
    return fake;
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final path = request.uri.path;
    paths.add(path);
    requests.add('${request.method} $path');
    final cookie = RegExp(
      r'session_id=([^;\s]+)',
    ).firstMatch(request.headers.value('cookie') ?? '')?.group(1);

    if (path == '/web/login' && request.method == 'GET') {
      request.response.headers.add(
        'set-cookie',
        'session_id=$pageSession; HttpOnly; Path=/',
      );
      return _html(
        request,
        200,
        '<form action="/web/login"><input type="hidden" name="csrf_token" '
        'value="token"/></form>',
      );
    }
    if (path == '/web/login') {
      final fields = Uri.splitQueryString(body);
      if (fields['password'] != 'pw') {
        return _html(
          request,
          200,
          '<p class="alert alert-danger">Wrong login/password</p>',
        );
      }
      request.response
        ..statusCode = 303
        ..headers.add(
          'location',
          twoFactor ? '/web/login/totp?redirect=' : '/odoo',
        )
        ..headers.add(
          'set-cookie',
          'session_id=$formSession; HttpOnly; Path=/',
        );
      _signedIn = !twoFactor;
      return request.response.close();
    }
    final signedIn = _signedIn && cookie == formSession;
    if (path == '/web/session/get_session_info') {
      if (!signedIn) return _json(request, _expired);
      return _json(request, {'result': _sessionInfo});
    }
    if (path.startsWith('/web/dataset/call_kw')) {
      if (!signedIn) return _json(request, _expired);
      final params = (jsonDecode(body) as Map)['params'] as Map;
      return _json(request, {
        'result': _callKw('${params['model']}.${params['method']}'),
      });
    }
    if (path == '/web/session/destroy' || path == '/web/session/authenticate') {
      return _json(request, {'result': null});
    }
    request.response.statusCode = 404;
    await request.response.close();
  }

  static Object? _callKw(String call) {
    switch (call) {
      case 'ir.module.module.search_count':
        return 1;
      case 'res.users.read':
        return [
          {
            'id': 2,
            'company_id': [1, 'My Company'],
            'company_ids': [1],
          },
        ];
      case 'res.users.has_group':
        return true;
      default:
        return false;
    }
  }

  static const _expired = {
    'error': {'code': 100, 'message': 'Odoo Session Expired'},
  };

  static const _sessionInfo = {
    'uid': 2,
    'db': 'picked_db',
    'username': 'mrp@example.com',
    'name': 'Maker',
    'partner_id': 3,
    'server_version': '18.0',
    'is_system': false,
    'is_internal_user': true,
    'user_context': {'lang': 'en_US', 'tz': 'UTC'},
  };

  static Future<void> _json(HttpRequest request, Object body) {
    request.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    return request.response.close();
  }

  static Future<void> _html(HttpRequest request, int status, String body) {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..write(body);
    return request.response.close();
  }
}
