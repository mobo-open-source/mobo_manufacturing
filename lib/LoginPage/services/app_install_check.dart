import '../../core/company/session/company_session_manager.dart';

/// Outcome of re-validating an active session's Manufacturing access.
enum ManufacturingAccessStatus {
  /// User may use the app (or the check could not be completed).
  granted,

  /// User is an internal user but lacks both `mrp` groups.
  denied,

  /// User is a portal / public (share) user.
  portalUser,
}

/// Utility class for verifying whether required backend modules are installed.
///
/// Uses company-aware RPC calls via [CompanySessionManager] to check
/// module installation status. Includes fallback connectivity validation
/// when module lookup fails.
class AppInstallCheck {
  /// A model each checked module owns, probed when `ir.module.module` cannot be
  /// read (see [isModuleInstalled]).
  static const _probeModels = {'mrp': 'mrp.production'};

  /// Checks whether a specific backend module is installed.
  ///
  /// Attempts to verify module installation using module registry lookup.
  /// If module lookup fails, falls back to reading a model the module owns
  /// (`mrp` → `mrp.production`), which succeeds only when the module is
  /// installed and the server reachable.
  ///
  /// Returns:
  /// • true → Module is installed
  /// • false → Module not installed or server unreachable
  ///
  /// Parameters:
  /// • moduleName → Technical name of the module to verify
  Future<bool> isModuleInstalled(String moduleName) async {
    try {
      final count = await CompanySessionManager.callKwWithCompany({
        'model': 'ir.module.module',
        'method': 'search_count',
        'args': [
          [
            ['name', '=', moduleName],
            ['state', '=', 'installed'],
          ],
        ],
        'kwargs': {},
      });
      return (count ?? 0) > 0;
    } catch (_) {
      // `ir.module.module` is readable only through `base_install_request`
      // (17-20 all auto-install it with `mail`), so fall back on the module's
      // own model. It is `mrp.production` rather than the `account.move` this
      // used to probe: `mrp` depends on product/stock/resource, never on
      // `account`, so that call fails on a healthy database without accounting.
      final probeModel = _probeModels[moduleName];
      if (probeModel == null) return false;
      try {
        await CompanySessionManager.callKwWithCompany({
          'model': probeModel,
          'method': 'search_count',
          'args': [[]],
          'kwargs': {'limit': 1},
        });
        return true;
      } catch (_) {
        return false;
      }
    }
  }

  /// Validates whether mandatory application modules are installed.
  ///
  /// Currently verifies installation of:
  /// • Manufacturing module (mrp)
  ///
  /// Returns:
  /// • true → Required modules available
  /// • false → One or more required modules missing
  Future<bool> checkRequiredModules() async {
    return await isModuleInstalled('mrp');
  }

  /// Checks whether the currently logged-in user is a portal / public
  /// (share) user.
  ///
  /// Returns false when the flag cannot be read, so a permission quirk or a
  /// dropped connection never locks out a legitimate internal user.
  Future<bool> isPortalUser() async {
    try {
      final session = await CompanySessionManager.getCurrentSession();
      final userId = session?.userId;
      if (userId == null) return false;

      final result = await CompanySessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [userId],
          ['share'],
        ],
        'kwargs': {},
      });
      if (result is List && result.isNotEmpty) {
        return result[0]['share'] == true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Re-validates an active session's Manufacturing access.
  ///
  /// Checks whether the currently logged-in user is a portal user, or lacks
  /// both Manufacturing access groups (`mrp.group_mrp_manager` and
  /// `mrp.group_mrp_user`).
  ///
  /// Used on app resume, since a portal downgrade or a group removal may have
  /// happened on the server after the user originally logged in.
  ///
  /// Returns:
  /// • [ManufacturingAccessStatus.portalUser] → Account is a share user
  /// • [ManufacturingAccessStatus.denied] → Server explicitly confirmed the
  ///   user lacks both groups
  /// • [ManufacturingAccessStatus.granted] → User has access, or the check
  ///   could not be completed (e.g. offline) — fails open so connectivity
  ///   issues don't lock out a legitimately authorized user.
  Future<ManufacturingAccessStatus> checkManufacturingAccess() async {
    try {
      final session = await CompanySessionManager.getCurrentSession();
      if (session == null) return ManufacturingAccessStatus.granted;

      final userId = session.userId;
      final majorVersion = session.version ?? 0;
      if (userId == null) return ManufacturingAccessStatus.granted;

      if (await isPortalUser()) {
        return ManufacturingAccessStatus.portalUser;
      }

      bool isManager;
      bool isUser;

      if (majorVersion >= 18) {
        isManager =
            await CompanySessionManager.callKwWithCompany({
              'model': 'res.users',
              'method': 'has_group',
              'args': [userId, 'mrp.group_mrp_manager'],
              'kwargs': {},
            }) ==
            true;

        isUser =
            await CompanySessionManager.callKwWithCompany({
              'model': 'res.users',
              'method': 'has_group',
              'args': [userId, 'mrp.group_mrp_user'],
              'kwargs': {},
            }) ==
            true;
      } else {
        isManager =
            await CompanySessionManager.callKwWithCompany({
              'model': 'res.users',
              'method': 'has_group',
              'args': ['mrp.group_mrp_manager'],
              'kwargs': {},
            }) ==
            true;

        isUser =
            await CompanySessionManager.callKwWithCompany({
              'model': 'res.users',
              'method': 'has_group',
              'args': ['mrp.group_mrp_user'],
              'kwargs': {},
            }) ==
            true;
      }

      return (isManager || isUser)
          ? ManufacturingAccessStatus.granted
          : ManufacturingAccessStatus.denied;
    } catch (_) {
      return ManufacturingAccessStatus.granted;
    }
  }
}
