import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'secure_storage_service.dart';

/// Keeps Odoo session ids in platform secure storage.
///
/// A session id signs in without a password, so it is stored like one. Older
/// versions kept it in plain SharedPreferences; an id still found there is
/// moved on first read, so updating the app does not sign anyone out.
class SessionStore {
  const SessionStore._();

  static const String _currentKey = 'odoo_session_current';

  /// Where older versions kept the active session id.
  static const String _legacyPrefKey = 'sessionId';

  static final SecureStorageService _secure = SecureStorageService();

  static String _accountKey(String url, String database, String userLogin) =>
      'odoo_session_${url}_${database}_$userLogin';

  /// The active account's session id, or an empty string.
  static Future<String> current() async {
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(_legacyPrefKey) ?? '';
    if (legacy.isEmpty) return _read(_currentKey);

    try {
      await _secure.write(_currentKey, legacy);
      await prefs.remove(_legacyPrefKey);
    } on PlatformException {
      // Left where it is, and moved on a later read.
    }
    return legacy;
  }

  /// Stores [sessionId] as the active one; an empty id clears it.
  static Future<void> saveCurrent(String sessionId) async {
    if (sessionId.isEmpty) return clearCurrent();
    await _secure.write(_currentKey, sessionId);
    await _removeLegacy();
  }

  static Future<void> clearCurrent() async {
    await _secure.delete(_currentKey);
    await _removeLegacy();
  }

  /// The session id of a saved account, or an empty string.
  static Future<String> ofAccount({
    required String url,
    required String database,
    required String userLogin,
  }) => _read(_accountKey(url, database, userLogin));

  static Future<void> saveForAccount({
    required String url,
    required String database,
    required String userLogin,
    required String sessionId,
  }) => _secure.write(_accountKey(url, database, userLogin), sessionId);

  static Future<void> clearForAccount({
    required String url,
    required String database,
    required String userLogin,
  }) => _secure.delete(_accountKey(url, database, userLogin));

  /// An unreadable id counts as signed out: the user can sign in again.
  static Future<String> _read(String key) async {
    try {
      return await _secure.read(key) ?? '';
    } on PlatformException {
      return '';
    }
  }

  static Future<void> _removeLegacy() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_legacyPrefKey);
  }
}
