import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/odoo_server_database.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/storage_service.dart';
import 'package:mobo_manufacturing_app/core/security/server_trust.dart';
import 'package:mobo_manufacturing_app/core/security/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Session ids live in secure storage, and ids an older version left in
/// SharedPreferences are moved there without signing anyone out.
void main() {
  Map<String, dynamic> account(String login, {String? sid}) => {
    'url': 'https://odoo.test',
    'database': 'db',
    'userLogin': login,
    'sessionId': ?sid,
  };

  Future<String> allPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getKeys().map((k) => '$k=${prefs.get(k)}').join('\n');
  }

  test('the active id of an older version is moved, not lost', () async {
    SharedPreferences.setMockInitialValues({'sessionId': 'old-sid'});

    expect(await SessionStore.current(), 'old-sid');
    expect(await allPreferences(), isNot(contains('old-sid')));
    expect(await SessionStore.current(), 'old-sid');
  });

  test('saved accounts of an older version keep their sessions', () async {
    SharedPreferences.setMockInitialValues({
      'loggedInAccounts': jsonEncode([
        account('a', sid: 'sid-a'),
        account('b', sid: 'sid-b'),
      ]),
    });

    for (var read = 0; read < 2; read++) {
      final accounts = await StorageService().getAccounts();
      expect(accounts.map((a) => a['sessionId']), ['sid-a', 'sid-b']);
      expect(await allPreferences(), isNot(contains('sid-')));
    }
  });

  test('a new account never reaches SharedPreferences with its id', () async {
    SharedPreferences.setMockInitialValues({});

    await StorageService().saveAccount(account('a', sid: 'sid-a'));

    expect(await allPreferences(), isNot(contains('sid-a')));
    expect((await StorageService().getAccounts()).single['sessionId'], 'sid-a');
  });

  test('removing an account removes its session', () async {
    SharedPreferences.setMockInitialValues({});
    await StorageService().saveAccount(account('a', sid: 'sid-a'));

    await StorageService().removeAccountByIdentity(
      url: 'https://odoo.test',
      database: 'db',
      userLogin: 'a',
    );

    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  test('wiping the preferences wipes the sessions, not the approved '
      'certificates', () async {
    SharedPreferences.setMockInitialValues({
      ServerTrust.prefsKey: '{"odoo.test:443":["AA"]}',
    });
    await SessionStore.saveCurrent('sid');
    await StorageService().saveAccount(account('a', sid: 'sid-a'));

    final prefs = await SharedPreferences.getInstance();
    await OdooServerDatabase.clearPreferencesKeepingDatabases(prefs);

    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    expect(prefs.getString(ServerTrust.prefsKey), contains('odoo.test:443'));
  });
}
