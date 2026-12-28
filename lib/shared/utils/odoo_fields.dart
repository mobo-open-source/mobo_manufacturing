import '../../core/company/session/company_session_manager.dart';

/// Cached `fields_get` lookups, so a version-dependent field is probed once per
/// session rather than before every write.
///
/// Odoo drops and renames fields between major versions — `stock.move.name` is
/// gone in 19, where a move's description derives from the product through
/// `description_picking` — and `write()` validates every key up front:
///
/// ```python
/// for field_name in vals:
///     try:
///         self._check_field_access(self._fields[field_name], 'write')
///     except KeyError as e:
///         raise ValueError(f"Invalid field {field_name!r} in {self._name!r}") from e
/// ```
///
/// One unknown key therefore rejects the *whole* payload, so the valid fields
/// alongside it are silently lost too. Probing lets a single codebase talk to
/// several server versions without hardcoding a version number per field.
class OdooFields {
  OdooFields._();

  static final Map<String, Set<String>> _cache = {};

  /// Whether [model] exposes [field] on the connected server.
  ///
  /// Deliberately **fails closed**: if the probe itself errors, this returns
  /// `false`. Callers use it to decide whether to append an optional field, so
  /// dropping that field on a bad probe still lets the essential ones save,
  /// whereas guessing `true` would fail the entire write again.
  static Future<bool> has(String model, String field) async {
    final fields = await _fieldsOf(model);
    return fields?.contains(field) ?? false;
  }

  /// Every field of [model] on the connected server, or null when it cannot be
  /// read — which includes a model that does not exist there, e.g. one of a
  /// module that is not installed.
  static Future<Set<String>?> of(String model) => _fieldsOf(model);

  /// Clears the cache — call after switching account or company, since the two
  /// sessions may point at servers on different versions.
  static void invalidate() => _cache.clear();

  static Future<Set<String>?> _fieldsOf(String model) async {
    final cached = _cache[model];
    if (cached != null) return cached;

    try {
      final response = await CompanySessionManager.callKwWithCompany({
        'model': model,
        'method': 'fields_get',
        'args': [
          <String>[],
          ['type'],
        ],
        'kwargs': {},
      });
      if (response is! Map) return null;
      final names = response.keys.map((key) => key.toString()).toSet();
      _cache[model] = names;
      return names;
    } catch (_) {
      return null;
    }
  }
}
