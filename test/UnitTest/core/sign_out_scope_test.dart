import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/service/hive/models.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/storage_service.dart';
import 'package:mobo_manufacturing_app/core/security/biometric_service.dart';
import 'package:mobo_manufacturing_app/core/security/session_store.dart';
import 'package:mobo_manufacturing_app/core/session/account_switcher.dart';
import 'package:mobo_manufacturing_app/core/session/user_scoped_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ending a session because its database expired must end only that account:
/// the other saved accounts, and their saved passwords, stay. The Logout
/// button keeps its own behaviour (everything goes).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;

  const server = 'https://odoo.example.com';
  const activePassword = 'odoo_pass_${server}_prod_expired@example.com';
  const passwordKeys = [
    'odoo_pass_${server}_prod_other@example.com',
    activePassword,
    'odoo_pass_${server}_staging_third@example.com',
  ];

  Map<String, dynamic> account(String login, {String db = 'prod'}) => {
    'url': 'https://odoo.example.com',
    'database': db,
    'userLogin': login,
    'userName': login,
    'userId': 2,
    'sessionId': 'sid-$login',
  };

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp('sign_out_scope_');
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

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      for (final key in passwordKeys) key: 'secret',
    });

    SharedPreferences.setMockInitialValues({
      'isLoggedIn': true,
      'url': 'https://odoo.example.com',
      'database': 'prod',
      'userLogin': 'expired@example.com',
      'sessionId': 'sid-expired',
      'userId': 2,
      'theme_mode': 'dark',
      'hasSeenGetStarted': true,
      'biometricEnabled': true,
      'loggedInAccounts': jsonEncode([
        account('other@example.com'),
        account('expired@example.com'),
        account('third@example.com', db: 'staging'),
      ]),
    });
  });

  Future<List<String>> savedLogins() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('loggedInAccounts');
    if (raw == null) return [];
    return [
      for (final a in jsonDecode(raw) as List)
        (a as Map)['userLogin'] as String,
    ];
  }

  test('keepOtherAccounts ends only the active account', () async {
    await AccountSwitcher.signOut(keepOtherAccounts: true);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('isLoggedIn'), isNull);
    expect(prefs.getString('sessionId'), isNull);
    expect(await savedLogins(), ['other@example.com', 'third@example.com']);
  });

  test('only the active account loses its saved password', () async {
    await AccountSwitcher.signOut(keepOtherAccounts: true);

    final stored = await const FlutterSecureStorage().readAll();
    expect(
      stored.keys.where((key) => key.startsWith('odoo_pass_')),
      unorderedEquals(passwordKeys.where((key) => key != activePassword)),
    );
  });

  test(
    'the other accounts keep their session, the ended one does not',
    () async {
      await AccountSwitcher.signOut(keepOtherAccounts: true);

      expect(await SessionStore.current(), isEmpty);
      final accounts = await StorageService().getAccounts();
      expect(accounts.map((a) => a['sessionId']), [
        'sid-other@example.com',
        'sid-third@example.com',
      ]);
      expect(
        await SessionStore.ofAccount(
          url: server,
          database: 'prod',
          userLogin: 'expired@example.com',
        ),
        isEmpty,
      );
    },
  );

  test('device preferences survive', () async {
    await AccountSwitcher.signOut(keepOtherAccounts: true);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_mode'), 'dark');
    expect(prefs.getBool('hasSeenGetStarted'), isTrue);
  });

  test('the Logout button still forgets every saved account', () async {
    await AccountSwitcher.signOut();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('isLoggedIn'), isNull);
    expect(await savedLogins(), isEmpty);
    expect(prefs.getString('theme_mode'), 'dark');
  });

  group('App Lock', () {
    test('Logout turns it off', () async {
      await AccountSwitcher.signOut();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('biometricEnabled') ?? false, isFalse);
      expect(await BiometricService().isEnabled(), isFalse);
      // The rest of the device's choices are still kept.
      expect(prefs.getString('theme_mode'), 'dark');
      expect(prefs.getBool('hasSeenGetStarted'), isTrue);
    });

    test('ending only the active account turns it off too', () async {
      await AccountSwitcher.signOut(keepOtherAccounts: true);

      expect(await BiometricService().isEnabled(), isFalse);
      expect(await savedLogins(), ['other@example.com', 'third@example.com']);
    });

    test('switching to another account keeps it', () async {
      // The switch drops the outgoing account's preferences, not the device's.
      await UserScopedCache.clearPrefs();

      expect(await BiometricService().isEnabled(), isTrue);
    });
  });
}
