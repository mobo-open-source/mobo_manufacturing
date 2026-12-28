import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/models/session_model.dart';
import 'package:mobo_manufacturing_app/core/security/secure_storage_service.dart';
import 'package:mobo_manufacturing_app/core/security/session_store.dart';
import 'package:mobo_manufacturing_app/core/session/previous_account.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Adding a second account overwrites the stored session as it signs in. If the
/// app then refuses that account (no Manufacturing module, or a user who may
/// not use it), the account the user was working in has to be put back before
/// they are returned to Configuration.
class _FakeSecureStorage extends SecureStorageService {
  final List<({String url, String database, String username})> deleted = [];

  @override
  Future<void> deletePassword({
    required String url,
    required String database,
    required String username,
  }) async {
    deleted.add((url: url, database: database, username: username));
  }
}

Map<String, dynamic> _entry(String url, String db, String login, int id) => {
  'url': url,
  'database': db,
  'userLogin': login,
  'userName': login,
  'userId': id,
  'sessionId': 'sid-$login',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const prevUrl = 'https://prev.example.com';
  const newUrl = 'http://new.example.com';

  final previousSession = SessionModel(
    sessionId: 'PREV-SESSION',
    userName: 'Previous User',
    userLogin: 'prev@example.com',
    userId: 2,
    serverVersion: '19.0',
    userLang: 'en_US',
    partnerId: 3,
    userTimezone: 'Asia/Kolkata',
    companyId: 1,
    companyName: 'Previous Co',
    isSystem: true,
    version: 19,
    allowedCompanyIds: const [1, 3],
  );

  PreviousAccount previous() => PreviousAccount(
    session: previousSession,
    url: prevUrl,
    database: 'prevdb',
  );

  /// What is on disk right after the refused account signed in.
  void signedInAsRefused({List<Map<String, dynamic>>? accounts}) {
    SharedPreferences.setMockInitialValues({
      'isLoggedIn': true,
      'url': newUrl,
      'database': 'newdb',
      'selectedDatabase': 'newdb',
      'sessionId': 'NEW-SESSION',
      'userName': 'New User',
      'userLogin': 'new@example.com',
      'userId': 9,
      'serverVersion': '18.0',
      'userLang': 'fr_FR',
      'partnerId': 77,
      'userTimezone': 'Europe/Paris',
      'companyId': 5,
      'company_name': 'New Co',
      'isSystem': false,
      'version': 18,
      'allowed_company_ids': ['5', '6'],
      'loggedInAccounts': jsonEncode(
        accounts ??
            [
              _entry(prevUrl, 'prevdb', 'prev@example.com', 2),
              _entry(newUrl, 'newdb', 'new@example.com', 9),
            ],
      ),
    });
  }

  Future<List<Map<String, dynamic>>> savedAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    return (jsonDecode(prefs.getString('loggedInAccounts')!) as List)
        .cast<Map<String, dynamic>>();
  }

  group('restore', () {
    test('signs the previous account back in', () async {
      signedInAsRefused();

      await previous().restore(
        addedUrl: newUrl,
        addedDatabase: 'newdb',
        secureStorage: _FakeSecureStorage(),
        reloadSession: (_) async {},
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('url'), prevUrl);
      expect(prefs.getString('database'), 'prevdb');
      expect(prefs.getString('selectedDatabase'), 'prevdb');
      expect(prefs.getBool('isLoggedIn'), isTrue);
      expect(await SessionStore.current(), 'PREV-SESSION');
      expect(prefs.getString('userLogin'), 'prev@example.com');
      expect(prefs.getString('userName'), 'Previous User');
      expect(prefs.getInt('userId'), 2);
      expect(prefs.getString('serverVersion'), '19.0');
      expect(prefs.getString('userLang'), 'en_US');
      expect(prefs.getInt('partnerId'), 3);
      expect(prefs.getString('userTimezone'), 'Asia/Kolkata');
      expect(prefs.getInt('companyId'), 1);
      expect(prefs.getString('company_name'), 'Previous Co');
      expect(prefs.getBool('isSystem'), isTrue);
      expect(prefs.getInt('version'), 19);
      expect(prefs.getStringList('allowed_company_ids'), ['1', '3']);
    });

    test('forgets the refused account and its password', () async {
      signedInAsRefused();
      final secure = _FakeSecureStorage();

      await previous().restore(
        addedUrl: newUrl,
        addedDatabase: 'newdb',
        secureStorage: secure,
        reloadSession: (_) async {},
      );

      final accounts = await savedAccounts();
      expect(accounts, hasLength(1));
      expect(accounts.single['userLogin'], 'prev@example.com');
      expect(accounts.single['url'], prevUrl);

      expect(secure.deleted, hasLength(1));
      expect(secure.deleted.single.url, newUrl);
      expect(secure.deleted.single.database, 'newdb');
      expect(secure.deleted.single.username, 'new@example.com');
    });

    test('keeps every other saved account', () async {
      signedInAsRefused(
        accounts: [
          _entry(prevUrl, 'prevdb', 'prev@example.com', 2),
          _entry('https://other.example.com', 'otherdb', 'other', 4),
          _entry(newUrl, 'newdb', 'new@example.com', 9),
        ],
      );

      await previous().restore(
        addedUrl: newUrl,
        addedDatabase: 'newdb',
        secureStorage: _FakeSecureStorage(),
        reloadSession: (_) async {},
      );

      final accounts = await savedAccounts();
      expect(accounts.map((a) => a['userLogin']), [
        'prev@example.com',
        'other',
      ]);
    });

    test('removes only the refused login when two share a server', () async {
      // Same server and database, different login: the previous account must
      // survive, even though url and database match.
      SharedPreferences.setMockInitialValues({
        'isLoggedIn': true,
        'url': prevUrl,
        'database': 'prevdb',
        'userLogin': 'colleague@example.com',
        'sessionId': 'COLLEAGUE-SESSION',
        'loggedInAccounts': jsonEncode([
          _entry(prevUrl, 'prevdb', 'prev@example.com', 2),
          _entry(prevUrl, 'prevdb', 'colleague@example.com', 8),
        ]),
      });
      final secure = _FakeSecureStorage();

      await previous().restore(
        addedUrl: prevUrl,
        addedDatabase: 'prevdb',
        secureStorage: secure,
        reloadSession: (_) async {},
      );

      final accounts = await savedAccounts();
      expect(accounts.map((a) => a['userLogin']), ['prev@example.com']);
      expect(secure.deleted.single.username, 'colleague@example.com');
    });

    test(
      'never removes the previous account when it is the one refused',
      () async {
        // Adding an account that is already there: it is both "added" and
        // "previous", and its entry and password must not be touched.
        SharedPreferences.setMockInitialValues({
          'isLoggedIn': true,
          'url': prevUrl,
          'database': 'prevdb',
          'userLogin': 'prev@example.com',
          'sessionId': 'SID',
          'loggedInAccounts': jsonEncode([
            _entry(prevUrl, 'prevdb', 'prev@example.com', 2),
          ]),
        });
        final secure = _FakeSecureStorage();

        await previous().restore(
          addedUrl: prevUrl,
          addedDatabase: 'prevdb',
          secureStorage: secure,
          reloadSession: (_) async {},
        );

        expect(await savedAccounts(), hasLength(1));
        expect(secure.deleted, isEmpty);
        expect(await SessionStore.current(), 'PREV-SESSION');
      },
    );

    test('reloads the session once, with the previous account', () async {
      signedInAsRefused();
      final reloaded = <PreviousAccount>[];

      final account = previous();
      await account.restore(
        addedUrl: newUrl,
        addedDatabase: 'newdb',
        secureStorage: _FakeSecureStorage(),
        reloadSession: (a) async => reloaded.add(a),
      );

      expect(reloaded, [same(account)]);
    });

    test(
      'a previous account with no company list clears the refused one\'s',
      () async {
        signedInAsRefused();
        final noCompanies = PreviousAccount(
          session: SessionModel(
            sessionId: 'PREV-SESSION',
            userLogin: 'prev@example.com',
            userId: 2,
          ),
          url: prevUrl,
          database: 'prevdb',
        );

        await noCompanies.restore(
          addedUrl: newUrl,
          addedDatabase: 'newdb',
          secureStorage: _FakeSecureStorage(),
          reloadSession: (_) async {},
        );

        // The refused account's companies must not scope the previous account's
        // requests.
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getStringList('allowed_company_ids'), isNull);
      },
    );
  });

  group('isAccount', () {
    test('matches on server, database and login together', () {
      final account = previous();
      expect(
        account.isAccount(
          url: prevUrl,
          database: 'prevdb',
          userLogin: 'prev@example.com',
        ),
        isTrue,
      );
      expect(
        account.isAccount(
          url: newUrl,
          database: 'prevdb',
          userLogin: 'prev@example.com',
        ),
        isFalse,
      );
      expect(
        account.isAccount(
          url: prevUrl,
          database: 'other',
          userLogin: 'prev@example.com',
        ),
        isFalse,
      );
      expect(
        account.isAccount(
          url: prevUrl,
          database: 'prevdb',
          userLogin: 'someone@else.com',
        ),
        isFalse,
      );
    });
  });

  group('capture', () {
    test('falls back to the session the flow was opened with', () async {
      // Not signed in as far as the session manager can tell, so the fallback
      // is what gets snapshotted, with the stored server details.
      SharedPreferences.setMockInitialValues({
        'url': prevUrl,
        'database': 'prevdb',
      });

      final captured = await PreviousAccount.capture(fallback: previousSession);

      expect(captured, isNotNull);
      expect(captured!.url, prevUrl);
      expect(captured.database, 'prevdb');
      expect(captured.session.sessionId, 'PREV-SESSION');
    });

    test('is null with nothing to go back to', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await PreviousAccount.capture(), isNull);

      // A session but no stored server is not restorable either.
      expect(await PreviousAccount.capture(fallback: previousSession), isNull);
    });
  });
}
