import 'package:hive_ce/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../BoM/service/bom_service.dart';
import '../../WorkCenters/service/work_center_service.dart';
import '../../MO/pages/MoForm/service/background_timer_service.dart';
import '../../MO/pages/MoList/service/hive/models.dart';
import '../../WorkOrders/data/work_order_timer_manager.dart';
import '../../shared/services/group_service.dart';
import '../../shared/services/lot_service.dart';
import '../../shared/utils/odoo_fields.dart';
import '../security/session_store.dart';

/// Everything cached on the device that belongs to *one* logged-in account.
///
/// The app keeps per-account state in three separate places, none of it
/// namespaced by user or database:
///   • SharedPreferences entries (company selection, cached profile) and the
///     session id in [SessionStore]
///   • Hive boxes holding Odoo master data (products, BOMs, users, work centers)
///   • in-memory singletons (running work order timers, group membership cache)
///
/// Any of it that survives an account change makes the next screen render — or
/// the next RPC answer with — the previous user's data. [clear] drops all three
/// in one place so no caller has to remember the full list.
class UserScopedCache {
  const UserScopedCache._();

  /// Preference keys owned by the active account.
  ///
  /// Device level preferences (theme, reduce motion, biometrics, URL history,
  /// onboarding flags) are deliberately absent — they belong to the device and
  /// must survive a switch.
  static const prefKeys = <String>[
    // Identity & session (the session id is in SessionStore)
    'userId',
    'userName',
    'userLogin',
    'username',
    'partnerId',
    'serverVersion',
    'userLang',
    'userTimezone',
    'version',
    'isSystem',
    'loginTimestamp',
    'logoutAction',
    'odoo_session_id_raw',
    // Company context
    'companyId',
    'company_name',
    'allowed_company_ids',
    'allowedCompanies',
    'selected_company_id',
    'selected_allowed_company_ids',
    'pending_company_id',
    // Cached server payloads
    'user_profile',
    'mapToken',
    // Running work order timers
    'active_timers_start',
    'active_timers_base',
  ];

  /// Drops every trace of the active account. Safe to call when nobody is
  /// logged in.
  ///
  /// In-memory singletons go first: [BackgroundTimerService.clearAllTimers]
  /// re-persists its (now empty) maps, so clearing prefs afterwards leaves
  /// nothing behind.
  static Future<void> clear() async {
    await clearInMemory();
    await clearOfflineBoxes();
    await clearPrefs();
  }

  /// Clears the account's SharedPreferences entries and session id, leaving
  /// device preferences untouched.
  static Future<void> clearPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefKeys) {
      await prefs.remove(key);
    }
    await SessionStore.clearCurrent();
  }

  /// Empties the Hive boxes holding the previous account's master data.
  ///
  /// Each box is typed, so it has to be opened with its own adapter type —
  /// reopening `products` as an untyped box throws once the typed box is open.
  static Future<void> clearOfflineBoxes() async {
    final products = Hive.isBoxOpen('products')
        ? Hive.box<HiveProduct>('products')
        : await Hive.openBox<HiveProduct>('products');
    final bom = Hive.isBoxOpen('bom')
        ? Hive.box<HiveBom>('bom')
        : await Hive.openBox<HiveBom>('bom');
    final users = Hive.isBoxOpen('users')
        ? Hive.box<HiveUserModel>('users')
        : await Hive.openBox<HiveUserModel>('users');
    final workCenters = Hive.isBoxOpen('workCenters')
        ? Hive.box<HiveWorkCenter>('workCenters')
        : await Hive.openBox<HiveWorkCenter>('workCenters');

    await products.clear();
    await bom.clear();
    await users.clear();
    await workCenters.clear();
  }

  /// Clears the singletons that outlive any widget tree.
  static Future<void> clearInMemory() async {
    // The next account may live on a server of a different Odoo version, so
    // any probed field list is no longer trustworthy.
    OdooFields.invalidate();
    BomService.clearCache();
    WorkCenterService.clearCache();
    GroupService.clearCache();
    LotService.clearCache();
    WorkOrderTimerManager().clearAll();
    await BackgroundTimerService().clearAllTimers();
  }

  /// Clears everything when the incoming identity differs from the stored one.
  ///
  /// Called from the single authentication entry point, so *every* login path
  /// (password, 2FA, add account) inherits the cleanup without repeating it.
  /// A session refresh for the same user is left alone — its caches are still
  /// valid and re-fetching them would be wasted work.
  ///
  /// Returns whether anything was cleared.
  static Future<bool> clearIfIdentityChanged({
    required String url,
    required String database,
    required String userLogin,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    final sameIdentity =
        (prefs.getString('url') ?? '') == url &&
        (prefs.getString('database') ?? '') == database &&
        (prefs.getString('userLogin') ?? '').toLowerCase() ==
            userLogin.toLowerCase();

    if (sameIdentity) return false;

    await clear();
    return true;
  }
}
