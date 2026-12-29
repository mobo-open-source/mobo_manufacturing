import 'package:shared_preferences/shared_preferences.dart';

import '../../MO/pages/MoForm/service/mo_production_service.dart' show OdooCall;
import '../../core/company/session/company_session_manager.dart';

/// Whether the signed-in user belongs to an Odoo group — the same question the
/// web client asks with `groups="..."` on a view element.
///
/// Odoo hides whole parts of a form from users outside a group (the
/// Operations tab of a bill of materials needs `mrp.group_mrp_routings`, the
/// unit of measure needs `uom.group_uom`), so a mobile form that wants to match
/// has to ask too.
class GroupService {
  GroupService._();

  /// Group answers, keyed by server + database + user + group.
  ///
  /// The key has to name the server and database: user id 2 on one Odoo
  /// instance is a different person from user id 2 on another, and keying on
  /// the id alone would hand the second one the first one's permissions.
  static final Map<String, bool> _cache = {};

  /// Forgets every cached answer — called when the active account changes.
  static void clearCache() => _cache.clear();

  /// Whether the user is in [groupXmlId] (`module.group_name`).
  ///
  /// [call] and [identity] exist for tests; the app uses the live session.
  ///
  /// **Fails open.** When the question itself cannot be answered (the network
  /// dropped, the server hiccuped) this returns [onError] and caches nothing,
  /// so the next call asks again. Callers pick the answer that is safe for
  /// them: a screen deciding whether to *show* something passes `true` (the
  /// server still enforces the real access rules on every write), one deciding
  /// whether to *skip* work passes `false`.
  static Future<bool> has(
    String groupXmlId, {
    bool onError = true,
    OdooCall? call,
    Future<({String key, int userId, int major})> Function()? identity,
  }) async {
    try {
      final who = await (identity ?? _identity)();
      final cacheKey = '${who.key}|$groupXmlId';
      final cached = _cache[cacheKey];
      if (cached != null) return cached;

      // Odoo 18 dropped the implicit `self.env.user` and expects the user id.
      final args = who.major >= 18 ? [who.userId, groupXmlId] : [groupXmlId];

      final send =
          call ??
          ((payload) => CompanySessionManager.callKwWithCompany(payload));
      final response = await send({
        'model': 'res.users',
        'method': 'has_group',
        'args': args,
        'kwargs': {},
      });

      final granted = response == true;
      _cache[cacheKey] = granted;
      return granted;
    } catch (_) {
      return onError;
    }
  }

  static Future<({String key, int userId, int major})> _identity() async {
    final session = await CompanySessionManager.getCurrentSession();
    final prefs = await SharedPreferences.getInstance();
    final userId = session?.userId ?? prefs.getInt('userId') ?? 0;
    return (
      key:
          '${prefs.getString('url') ?? ''}|'
          '${prefs.getString('database') ?? ''}|$userId',
      userId: userId,
      major: session?.version ?? 0,
    );
  }
}
