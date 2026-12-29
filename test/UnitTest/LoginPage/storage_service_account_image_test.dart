import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The account switcher showed the signed-in user's photo on other accounts.
///
/// The dashboard used to find "the account to update" by `userId` alone, but
/// every Odoo database numbers its users from the same small integers (the
/// admin is 2 almost everywhere), so accounts on different servers or
/// databases collide and the first one found got the wrong photo.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> account(
    String url,
    String database,
    String login, {
    int userId = 2,
    String image = '',
  }) => {
    'url': url,
    'database': database,
    'userLogin': login,
    'userName': login,
    'userId': userId,
    'image': image,
  };

  Future<void> signedInAs(
    String url,
    String database,
    String login,
    List<Map<String, dynamic>> accounts,
  ) async {
    SharedPreferences.setMockInitialValues({
      'url': url,
      'database': database,
      'userLogin': login,
      'loggedInAccounts': jsonEncode(accounts),
    });
  }

  Future<List<Map<String, dynamic>>> stored() => StorageService().getAccounts();

  test(
    'only the signed-in account gets the photo when user ids collide',
    () async {
      // Same `userId` (2) on two servers: the case that broke the switcher.
      await signedInAs('https://b.example.com', 'db_b', 'admin', [
        account('https://a.example.com', 'db_a', 'admin', image: 'PHOTO_A'),
        account('https://b.example.com', 'db_b', 'admin', image: ''),
      ]);

      await StorageService().updateCurrentAccountImage('PHOTO_B');

      final accounts = await stored();
      expect(accounts[0]['image'], 'PHOTO_A', reason: 'other server untouched');
      expect(accounts[1]['image'], 'PHOTO_B');
    },
  );

  test('the same login on another database is not touched', () async {
    await signedInAs('https://a.example.com', 'db_two', 'admin', [
      account('https://a.example.com', 'db_one', 'admin', image: 'PHOTO_ONE'),
      account('https://a.example.com', 'db_two', 'admin', image: ''),
    ]);

    await StorageService().updateCurrentAccountImage('PHOTO_TWO');

    final accounts = await stored();
    expect(accounts[0]['image'], 'PHOTO_ONE');
    expect(accounts[1]['image'], 'PHOTO_TWO');
  });

  test('another login on the same database is not touched', () async {
    await signedInAs('https://a.example.com', 'db', 'maria', [
      account(
        'https://a.example.com',
        'db',
        'admin',
        userId: 2,
        image: 'ADMIN',
      ),
      account('https://a.example.com', 'db', 'maria', userId: 7),
    ]);

    await StorageService().updateCurrentAccountImage('MARIA');

    final accounts = await stored();
    expect(accounts[0]['image'], 'ADMIN');
    expect(accounts[1]['image'], 'MARIA');
  });

  test('keeps the account order instead of moving it to the end', () async {
    await signedInAs('https://a.example.com', 'db_a', 'admin', [
      account('https://a.example.com', 'db_a', 'admin'),
      account('https://b.example.com', 'db_b', 'admin', image: 'PHOTO_B'),
      account('https://c.example.com', 'db_c', 'admin', image: 'PHOTO_C'),
    ]);

    await StorageService().updateCurrentAccountImage('PHOTO_A');

    final accounts = await stored();
    expect(accounts.map((a) => a['url']), [
      'https://a.example.com',
      'https://b.example.com',
      'https://c.example.com',
    ]);
    expect(accounts.map((a) => a['image']), ['PHOTO_A', 'PHOTO_B', 'PHOTO_C']);
  });

  test('never adds an entry for an account that is not stored', () async {
    await signedInAs('https://x.example.com', 'db_x', 'ghost', [
      account('https://a.example.com', 'db_a', 'admin', image: 'PHOTO_A'),
    ]);

    await StorageService().updateCurrentAccountImage('PHOTO_X');

    final accounts = await stored();
    expect(accounts, hasLength(1));
    expect(accounts.single['image'], 'PHOTO_A');
  });

  test('does nothing while the signed-in identity is unknown', () async {
    await signedInAs('', '', '', [
      account('https://a.example.com', 'db_a', 'admin', image: 'PHOTO_A'),
    ]);

    await StorageService().updateCurrentAccountImage('PHOTO_X');

    expect((await stored()).single['image'], 'PHOTO_A');
  });
}
