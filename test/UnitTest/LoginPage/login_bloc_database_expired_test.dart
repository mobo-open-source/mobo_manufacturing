import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/bloc/login/login_bloc.dart';
import 'package:mobo_manufacturing_app/LoginPage/bloc/login/login_event.dart';
import 'package:mobo_manufacturing_app/LoginPage/bloc/login/login_state.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/auth_service.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/network_service.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/storage_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/session_service.dart';
import 'package:mobo_manufacturing_app/shared/utils/access_errors.dart';
import 'package:mobo_manufacturing_app/shared/utils/database_expiry.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockNetwork extends Mock implements NetworkService {}

class _MockAuth extends Mock implements AuthService {}

class _MockStorage extends Mock implements StorageService {}

class _MockSession extends Mock implements SessionService {}

/// The expiry message contains "database", which the bloc's text classifiers
/// read as a wrong database — so it is matched on its type, first.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockSession session;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    session = _MockSession();
  });

  LoginBloc build() =>
      LoginBloc(_MockNetwork(), _MockAuth(), _MockStorage(), session);

  void loginThrows(Object error) {
    when(
      () => session.login(
        serverUrl: any(named: 'serverUrl'),
        database: any(named: 'database'),
        userLogin: any(named: 'userLogin'),
        password: any(named: 'password'),
      ),
    ).thenThrow(error);
  }

  final submit = LoginSubmitted(
    url: 'odoo.example.com',
    protocol: 'https://',
    database: 'prod',
    username: 'user',
    password: 'secret',
  );

  blocTest<LoginBloc, LoginState>(
    'an expired database sets databaseExpired, with no inline error',
    build: () {
      loginThrows(const DatabaseExpiredException());
      return build();
    },
    act: (bloc) => bloc.add(submit),
    expect: () => [
      const LoginState(loading: true),
      const LoginState(databaseExpired: true),
    ],
  );

  blocTest<LoginBloc, LoginState>(
    'an expired database is not shown as a wrong database',
    build: () {
      loginThrows(const DatabaseExpiredException());
      return build();
    },
    act: (bloc) => bloc.add(submit),
    verify: (bloc) {
      expect(bloc.state.error, isNull);
      expect(bloc.state.databaseExpired, isTrue);
      expect(bloc.state.accessDenied, isFalse);
      expect(bloc.state.moduleMissing, isFalse);
    },
  );

  blocTest<LoginBloc, LoginState>(
    'a new attempt clears a previous expiry',
    build: () {
      var calls = 0;
      when(
        () => session.login(
          serverUrl: any(named: 'serverUrl'),
          database: any(named: 'database'),
          userLogin: any(named: 'userLogin'),
          password: any(named: 'password'),
        ),
      ).thenAnswer((_) async {
        if (calls++ == 0) throw const DatabaseExpiredException();
        return false;
      });
      return build();
    },
    act: (bloc) async {
      bloc.add(submit);
      await Future<void>.delayed(Duration.zero);
      bloc.add(submit);
    },
    verify: (bloc) {
      expect(bloc.state.databaseExpired, isFalse);
      expect(bloc.state.error, 'Authentication failed.');
    },
  );

  group('ordinary errors classify as before', () {
    Future<LoginState> failWith(Object error) async {
      loginThrows(error);
      final bloc = build();
      bloc.add(submit);
      final settled = await bloc.stream.firstWhere((s) => !s.loading);
      await bloc.close();
      return settled;
    }

    test('a wrong password is still an incorrect-credentials error', () async {
      final state = await failWith(Exception('Wrong login/password'));

      expect(state.databaseExpired, isFalse);
      expect(
        state.error,
        'Incorrect username or password. Please check your login '
        'credentials.',
      );
    });

    test(
      'a missing database is still a database-not-available error',
      () async {
        final state = await failWith(Exception('Database "prod" not found'));

        expect(state.databaseExpired, isFalse);
        expect(
          state.error,
          'Selected database is not available. Please choose a different '
          'database.',
        );
      },
    );

    test('an invalid database falls through to the generic error', () async {
      final state = await failWith(Exception('invalid database'));

      expect(state.databaseExpired, isFalse);
      expect(
        state.error,
        'Login failed. Please check your credentials and server settings.',
      );
    });

    test('a portal user is still an access-denied refusal', () async {
      final state = await failWith(Exception(kPortalUserAccessDeniedError));

      expect(state.databaseExpired, isFalse);
      expect(state.accessDenied, isTrue);
      expect(state.isPortalUser, isTrue);
    });

    test('a missing module is still a module-missing refusal', () async {
      final state = await failWith(Exception('Module Not Installed'));

      expect(state.databaseExpired, isFalse);
      expect(state.moduleMissing, isTrue);
    });
  });
}
