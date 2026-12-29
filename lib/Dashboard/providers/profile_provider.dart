import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/company/session/company_session_manager.dart';
import '../../shared/utils/image_utils.dart';
import '../../shared/utils/odoo_error.dart';
import '../services/setting_service.dart';

/// Owns the current user's profile: fetching, editing and saving it against
/// whichever Odoo release (16 through 19+) the active session is connected to.
///
/// The tricky part is `phone`/`mobile`: neither has a fixed home. `mobile`
/// lives on `res.partner` on 16/17/18, was removed there on 19, and may
/// instead live on `res.users.mobile_phone` when the `hr` module is
/// installed. `phone` can likewise be `res.users.work_phone` (via `hr`) or
/// `res.partner.phone`. Both are resolved once per account with `fields_get`
/// and cached — see [_getPhoneFieldName] / [_getPartnerMobileFieldName] —
/// instead of guessing from the server version alone, so editing either field
/// actually saves regardless of which modules are installed.
class ProfileProvider extends ChangeNotifier {
  bool _isLoading = true;
  Map<String, dynamic>? _userData;
  Uint8List? _userAvatar;
  String? _error;
  bool _hasInternet = true;
  List<Map<String, dynamic>> _countries = [];
  List<Map<String, dynamic>> _states = [];
  bool _isLoadingCountries = false;
  bool _isLoadingStates = false;

  /// True once every fetch [initialize] kicks off — the profile read *and*
  /// the countries list — has settled at least once, success or failure.
  ///
  /// A cached profile can make [_userData] non-null almost instantly, well
  /// before the live network read (or the countries list the address dialog
  /// needs) has actually finished. Gating the screen's first paint on this
  /// instead of on `userData != null` means the shimmer stays up for the
  /// whole initial load and the screen appears once, fully populated,
  /// instead of flashing stale cached values and then jumping as each fetch
  /// trickles in. Deliberately sticky — set once and never cleared — so a
  /// later pull-to-refresh uses its own [RefreshIndicator] spinner rather
  /// than re-showing the full-screen shimmer.
  bool _initialLoadComplete = false;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  static const String _cacheKeyUser = 'user_profile_cache';

  bool get isLoading => _isLoading;
  bool get initialLoadComplete => _initialLoadComplete;
  Map<String, dynamic>? get userData => _userData;
  Uint8List? get userAvatar => _userAvatar;

  String? get userAvatarBase64 => binaryToBase64(_userData?['image_1920']);

  String? get error => _error;
  bool get hasInternet => _hasInternet;
  List<Map<String, dynamic>> get countries => _countries;
  List<Map<String, dynamic>> get states => _states;
  bool get isLoadingCountries => _isLoadingCountries;
  bool get isLoadingStates => _isLoadingStates;

  String normalizeForEdit(dynamic value) {
    if (value == null) return '';
    if (value is bool) return value ? 'true' : '';
    final s = value.toString().trim();
    return (s.toLowerCase() == 'false' || s.isEmpty) ? '' : s;
  }

  // ------------------------------------------------- field discovery & cache

  /// `res.users` fields read when the server's own field list can't be
  /// discovered (e.g. the `fields_get` probe itself failed).
  static const List<String> _fallbackUserFields = [
    'name',
    'login',
    'email',
    'website',
    'function',
    'image_1920',
    'company_id',
    'partner_id',
    'tz',
  ];

  /// `res.partner` fields the profile wants, in read order. `phone`/`mobile`
  /// are deliberately absent — both are resolved per server, see
  /// [_getPhoneFieldName] / [_getPartnerMobileFieldName].
  static const List<String> _wantedPartnerFields = [
    'street',
    'street2',
    'city',
    'zip',
    'state_id',
    'country_id',
    'parent_id',
  ];

  /// Which model owns each row the screen can show, so availability is
  /// checked against the schema of the model that actually stores it.
  static const Map<String, String> _profileFieldOwner = {
    'name': 'res.users',
    'email': 'res.users',
    'website': 'res.users',
    'function': 'res.users',
    'image_1920': 'res.users',
    'company_id': 'res.users',
    'tz': 'res.users',
    'street': 'res.partner',
    'street2': 'res.partner',
    'city': 'res.partner',
    'zip': 'res.partner',
    'state_id': 'res.partner',
    'country_id': 'res.partner',
    'parent_id': 'res.partner',
  };

  List<String>? _profileUserFieldsCache;
  String? _profileFieldsAccountKey;
  Set<String> _discoveredUserFields = {};
  Set<String> _discoveredPartnerFields = {};
  bool _userFieldsDiscovered = false;
  bool _partnerFieldsDiscovered = false;

  /// Which field holds the mobile number on this server, and which model it
  /// lives on (`res.partner`, or `res.users` when resolved through `hr`).
  String? _partnerMobileFieldNameCache;
  String? _mobileFieldModel;
  String? _mobileFieldAccountKey;
  bool _mobileFieldResolved = false;

  /// What the connected server's *version* implies about
  /// `res.partner.mobile`, independent of the field probe: true below 19.
  /// Stands in until the probe answers so the Mobile row follows the release
  /// instead of defaulting to "assume it exists".
  bool? _versionSaysMobileExists;

  /// Which field holds the phone number, and which model it lives on. Same
  /// pair as the mobile cache above.
  String? _phoneFieldName;
  String? _phoneFieldModel;
  String? _phoneFieldAccountKey;
  bool _phoneFieldResolved = false;

  bool get hasPhoneField =>
      _phoneFieldResolved ? _phoneFieldName != null : true;

  bool? get hasMobileField => _mobileFieldResolved
      ? _partnerMobileFieldNameCache != null
      : _versionSaysMobileExists;

  /// Whether the connected server exposes [field], so the screen can leave a
  /// row out entirely instead of offering an edit the server cannot store.
  ///
  /// True while discovery hasn't run for the owning model, so a cached
  /// profile paints its rows immediately rather than flashing them away.
  bool isProfileFieldAvailable(String field) {
    if (field == 'mobile') return hasMobileField ?? true;
    if (field == 'phone') return hasPhoneField;
    switch (_profileFieldOwner[field]) {
      case 'res.users':
        return _userFieldsDiscovered
            ? _discoveredUserFields.contains(field)
            : true;
      case 'res.partner':
        return _partnerFieldsDiscovered
            ? _discoveredPartnerFields.contains(field)
            : true;
      default:
        return true;
    }
  }

  /// Identity of the connected account, used to scope every cache above so a
  /// name resolved for one server is never reused for another after an
  /// account switch.
  Future<String?> _accountKey() async {
    final session = await CompanySessionManager.getCurrentSession();
    if (session == null) return null;
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString('url') ?? '';
    final db = prefs.getString('database') ?? '';
    return '$url|$db|${session.userId}';
  }

  /// This model's `fields_get`, keyed by field name, with `type`/`related`/
  /// `depends` so a caller can tell a plain stored column from one that merely
  /// proxies another record's (which behaves very differently on write).
  /// Throws on RPC failure, deliberately not swallowed here.
  Future<Map<String, Map<String, dynamic>>> _describeFields(
    String model,
  ) async {
    final result = await CompanySessionManager.callKwWithCompany({
      'model': model,
      'method': 'fields_get',
      'args': [
        <String>[],
        ['type', 'related', 'depends'],
      ],
      'kwargs': const {},
    });
    if (result is! Map) return const {};
    return result.map(
      (key, value) => MapEntry(
        '$key',
        value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{},
      ),
    );
  }

  /// True when [describe] shows the field reads/writes the user's
  /// `hr.employee` rather than `res.users` itself.
  ///
  /// Odoo 17-19 declare these as `related='employee_id.<field>'`, which
  /// `fields_get` reports under `related`. Odoo 20 re-declared them in `hr`
  /// (`related_employee_field`) as compute+inverse fields with no `related`
  /// at all, so the only trace left is `depends: ['employee_id.<field>']`.
  /// Missing that makes a user without an employee look like they have one,
  /// and the write then lands on an empty recordset and is silently dropped.
  @visibleForTesting
  static bool isEmployeeBacked(Map<String, dynamic>? describe) {
    final related = describe?['related'];
    if (related is String && related.startsWith('employee_id.')) return true;
    if (related is List &&
        related.isNotEmpty &&
        '${related.first}' == 'employee_id') {
      return true;
    }
    final depends = describe?['depends'];
    return depends is List &&
        depends.any((dep) => '$dep'.startsWith('employee_id.'));
  }

  bool _isEmployeeBacked(Map<String, dynamic>? describe) =>
      isEmployeeBacked(describe);

  /// Whether the signed-in user has an `hr.employee` behind them for the
  /// company the request runs under. Reading `employee_id` alone takes the
  /// same-user sudo path and works for any user, not just HR staff.
  Future<bool> _hasLinkedEmployee(int userId) async {
    final rows = await CompanySessionManager.callKwWithCompany({
      'model': 'res.users',
      'method': 'read',
      'args': [
        [userId],
        ['employee_id'],
      ],
      'kwargs': const {},
    });
    if (rows is! List || rows.isEmpty) return false;
    final value = (rows.first as Map)['employee_id'];
    return value is List && value.isNotEmpty;
  }

  /// Reads one resolved `res.users` field value on its own. Deliberately a
  /// separate, single-field read: `res.users.read` only takes the same-user
  /// sudo path when *every* requested field is self-readable, and `hr` puts
  /// `mobile_phone`/`work_phone` there. Asked for alone it comes back for any
  /// user; asked for alongside the rest of the profile it would lose that
  /// bypass and fall back to plain ACLs on `hr.employee`.
  Future<String?> _readUserFieldValue(int userId, String field) async {
    try {
      final rows = await CompanySessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [userId],
          [field],
        ],
        'kwargs': const {},
      });
      if (rows is! List || rows.isEmpty) return null;
      final value = (rows.first as Map)[field];
      if (value == null || value == false) return null;
      final text = value.toString();
      return text.isEmpty || text == 'false' ? null : text;
    } catch (_) {
      return null;
    }
  }

  /// Resolves which field holds the phone number and which model it lives on.
  ///
  /// `res.users` is probed *first*: `hr` puts `work_phone` there — the number
  /// Odoo's own user form shows as "Work Phone" — whereas
  /// `res.partner.phone` survives on every release, so probing the partner
  /// first would always win and the app would show a different number from
  /// the one the user sees in Odoo. Falls back to `res.partner.phone`.
  Future<String?> _getPhoneFieldName() async {
    final accountKey = await _accountKey();
    if (_phoneFieldAccountKey != accountKey) {
      _phoneFieldAccountKey = accountKey;
      _phoneFieldResolved = false;
      _phoneFieldName = null;
      _phoneFieldModel = null;
    }
    if (_phoneFieldResolved) return _phoneFieldName;

    try {
      final session = await CompanySessionManager.getCurrentSession();
      final userFields = await _describeFields('res.users');
      const userCandidates = ['work_phone', 'x_studio_work_phone'];
      for (final name in userCandidates) {
        final describe = userFields[name];
        if (describe == null) continue;
        if (_isEmployeeBacked(describe) &&
            session?.userId != null &&
            !await _hasLinkedEmployee(session!.userId!)) {
          continue;
        }
        _phoneFieldName = name;
        _phoneFieldModel = 'res.users';
        _phoneFieldResolved = true;
        return name;
      }

      final partnerFields = await _describeFields('res.partner');
      if (partnerFields.containsKey('phone')) {
        _phoneFieldName = 'phone';
        _phoneFieldModel = 'res.partner';
        _phoneFieldResolved = true;
        return 'phone';
      }

      _phoneFieldName = null;
      _phoneFieldModel = null;
      _phoneFieldResolved = true;
      return null;
    } catch (_) {
      // Not marked resolved, so a probe that failed on a dropped connection is
      // retried. `phone` on the partner is the safe stand-in meanwhile: it is
      // defined on every supported release.
      _phoneFieldName = null;
      _phoneFieldModel = null;
      return 'phone';
    }
  }

  Future<void> _primeMobileFieldVersionGuess() async {
    final accountKey = await _accountKey();
    if (_mobileFieldAccountKey != accountKey) {
      _mobileFieldAccountKey = accountKey;
      _mobileFieldResolved = false;
      _partnerMobileFieldNameCache = null;
      _mobileFieldModel = null;
      _versionSaysMobileExists = null;
    }
    if (_versionSaysMobileExists != null || _mobileFieldResolved) return;
    try {
      final session = await CompanySessionManager.getCurrentSession();
      // Odoo 19 removed `mobile` from res.partner, merging it into `phone`.
      _versionSaysMobileExists = (session?.version ?? 18) < 19;
    } catch (_) {
      // Left null: falls through to the screen's own `?? true`.
    }
  }

  /// Resolves which field holds the mobile number and which model it lives
  /// on, caching both. Odoo 19 removed `res.partner.mobile`, so the standard
  /// name is only probed on releases that still define it. `hr`'s
  /// `res.users.mobile_phone` (related through `employee_id`) is checked
  /// after the partner candidates, since a plain `res.partner.mobile`/Studio
  /// field is where Odoo's own contact form puts the number.
  Future<String?> _getPartnerMobileFieldName() async {
    await _primeMobileFieldVersionGuess();
    final accountKey = await _accountKey();
    if (_mobileFieldAccountKey != accountKey) {
      _mobileFieldAccountKey = accountKey;
      _mobileFieldResolved = false;
      _partnerMobileFieldNameCache = null;
      _mobileFieldModel = null;
      _versionSaysMobileExists = null;
    }

    if (_mobileFieldResolved) return _partnerMobileFieldNameCache;

    final session = await CompanySessionManager.getCurrentSession();
    final versionSaysMobileExists = (session?.version ?? 18) < 19;
    _versionSaysMobileExists = versionSaysMobileExists;

    try {
      final partnerFields = await _describeFields('res.partner');
      final candidates = <String>[
        if (versionSaysMobileExists) 'mobile',
        'mobile_phone',
        'x_studio_mobile_phone',
      ];
      for (final name in candidates) {
        if (partnerFields.containsKey(name)) {
          _partnerMobileFieldNameCache = name;
          _mobileFieldModel = 'res.partner';
          _mobileFieldResolved = true;
          return name;
        }
      }

      final userFields = await _describeFields('res.users');
      const userCandidates = ['mobile_phone', 'x_studio_mobile_phone'];
      for (final name in userCandidates) {
        final describe = userFields[name];
        if (describe == null) continue;
        if (_isEmployeeBacked(describe) &&
            session?.userId != null &&
            !await _hasLinkedEmployee(session!.userId!)) {
          continue;
        }
        _partnerMobileFieldNameCache = name;
        _mobileFieldModel = 'res.users';
        _mobileFieldResolved = true;
        return name;
      }

      _partnerMobileFieldNameCache = null;
      _mobileFieldModel = null;
      _mobileFieldResolved = true;
      return null;
    } catch (_) {
      _partnerMobileFieldNameCache = null;
      _mobileFieldModel = null;
      return versionSaysMobileExists ? 'mobile' : null;
    }
  }

  Map<String, dynamic> _normalizePartnerUpdates(Map<String, dynamic> updates) {
    final out = <String, dynamic>{};
    updates.forEach((key, value) {
      out[key == 'mobile_phone' ? 'mobile' : key] = value;
    });
    return out;
  }

  /// Renames the canonical `mobile` key to whatever `res.partner` field this
  /// server actually has, or drops it when mobile lives elsewhere / nowhere.
  Future<Map<String, dynamic>> _preparePartnerUpdatesForServer(
    Map<String, dynamic> normalized,
  ) async {
    if (!normalized.containsKey('mobile')) return normalized;
    final fieldName = await _getPartnerMobileFieldName();
    if (fieldName == null || _mobileFieldModel != 'res.partner') {
      final copy = Map<String, dynamic>.from(normalized);
      copy.remove('mobile');
      return copy;
    }
    if (fieldName == 'mobile') return normalized;
    final copy = Map<String, dynamic>.from(normalized);
    final value = copy.remove('mobile');
    copy[fieldName] = value;
    return copy;
  }

  // ------------------------------------------------------------- lifecycle

  Future<void> initialize() async {
    _startConnectivityListener();
    await loadCachedUser();
    // Run concurrently: the countries list is independent of the profile
    // read, and both need to be done before [_initialLoadComplete] flips —
    // no reason to make the screen wait for them one after another. Both
    // methods swallow their own errors and always resolve, so this can't
    // hang the initial load on a failed fetch.
    await Future.wait([fetchUserProfile(), loadCountries()]);
    _initialLoadComplete = true;
    notifyListeners();
  }

  void _startConnectivityListener() {
    _connectivitySub = Connectivity().onConnectivityChanged.listen((_) async {
      _hasInternet = await _checkInternet();
      notifyListeners();
    });

    _checkInternet().then((hasNet) {
      _hasInternet = hasNet;
      notifyListeners();
    });
  }

  Future<bool> _checkInternet() async {
    try {
      final result = await InternetAddress.lookup('one.one.one.one');
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> loadCachedUser() async {
    await _primeMobileFieldVersionGuess();
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKeyUser);
      if (cached != null && cached.isNotEmpty) {
        final data = jsonDecode(cached) as Map<String, dynamic>;
        _userData = data;
        _userAvatar = _normalizeImage(data) ?? _userAvatar;
        _isLoading = false;
        notifyListeners();
      }
    } catch (_) {
      // An unreadable cache is skipped: the profile loads from the server.
    }
  }

  Future<void> _resolveProfileFields() async {
    final accountKey = await _accountKey();
    if (_profileFieldsAccountKey != accountKey) {
      _profileFieldsAccountKey = accountKey;
      _profileUserFieldsCache = null;
      _discoveredUserFields = {};
      _discoveredPartnerFields = {};
      _userFieldsDiscovered = false;
      _partnerFieldsDiscovered = false;
    }
    await _ensurePartnerFieldsDiscovered();
    if (_profileUserFieldsCache != null) return;

    try {
      final described = await _describeFields('res.users');
      if (described.isEmpty) {
        _profileUserFieldsCache = _fallbackUserFields;
        return;
      }
      const skippedTypes = {'one2many', 'many2many'};
      final fields = <String>[];
      described.forEach((name, describe) {
        final type = describe['type']?.toString() ?? '';
        if (skippedTypes.contains(type)) return;
        if (type == 'binary' && name != 'image_1920') return;
        if (_isEmployeeBacked(describe)) return;
        fields.add(name);
      });
      if (fields.isEmpty) {
        _profileUserFieldsCache = _fallbackUserFields;
        return;
      }
      fields.sort();
      _profileUserFieldsCache = fields;
      _discoveredUserFields = fields.toSet();
      _userFieldsDiscovered = true;
    } catch (_) {
      _profileUserFieldsCache = _fallbackUserFields;
    }
  }

  Future<void> _ensurePartnerFieldsDiscovered() async {
    if (_partnerFieldsDiscovered) return;
    try {
      _discoveredPartnerFields = (await _describeFields(
        'res.partner',
      )).keys.toSet();
      _partnerFieldsDiscovered = _discoveredPartnerFields.isNotEmpty;
    } catch (_) {
      _discoveredPartnerFields = {};
    }
  }

  Future<void> fetchUserProfile() async {
    if (_userData == null) _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final session = await CompanySessionManager.getCurrentSession();
      if (session == null || session.userId == null) {
        _isLoading = false;
        notifyListeners();
        return;
      }
      final userId = session.userId!;

      Future<dynamic> readUser(List<String> fields) =>
          CompanySessionManager.callKwWithCompany({
            'model': 'res.users',
            'method': 'read',
            'args': [
              [userId],
              fields,
            ],
            'kwargs': {},
          });

      await _resolveProfileFields();
      final wanted = _profileUserFieldsCache ?? _fallbackUserFields;
      dynamic res;
      try {
        res = await readUser(wanted);
      } catch (_) {
        _profileUserFieldsCache = null;
        res = await readUser(_fallbackUserFields);
      }

      if (res is List && res.isNotEmpty) {
        final data = Map<String, dynamic>.from(res.first as Map);

        final partner = data['partner_id'];
        if (partner is List && partner.isNotEmpty) {
          try {
            final mobileFieldName = await _getPartnerMobileFieldName();
            final mobileOnUsers = _mobileFieldModel == 'res.users';
            final phoneFieldName = await _getPhoneFieldName();
            final phoneOnUsers = _phoneFieldModel == 'res.users';

            final fields = _partnerFieldsDiscovered
                ? _wantedPartnerFields
                      .where(_discoveredPartnerFields.contains)
                      .toList()
                : List<String>.from(_wantedPartnerFields);
            if (mobileFieldName != null && !mobileOnUsers) {
              fields.add(mobileFieldName);
            }
            if (phoneFieldName != null && !phoneOnUsers) {
              fields.add(phoneFieldName);
            }

            if (fields.isNotEmpty) {
              final partnerRes = await CompanySessionManager.callKwWithCompany({
                'model': 'res.partner',
                'method': 'read',
                'args': [
                  [partner[0]],
                  fields,
                ],
                'kwargs': {},
              });

              if (partnerRes is List && partnerRes.isNotEmpty) {
                final partnerData = Map<String, dynamic>.from(
                  partnerRes.first as Map,
                );
                for (final field in fields) {
                  data[field] = partnerData[field];
                }

                String? mobileValue;
                if (mobileFieldName != null) {
                  mobileValue = mobileOnUsers
                      ? await _readUserFieldValue(userId, mobileFieldName)
                      : _cleanServerText(partnerData[mobileFieldName]);
                }
                data['mobile'] = mobileValue ?? '';

                String? phoneValue;
                if (phoneFieldName != null) {
                  phoneValue = phoneOnUsers
                      ? await _readUserFieldValue(userId, phoneFieldName)
                      : _cleanServerText(partnerData[phoneFieldName]);
                }
                data['phone'] = phoneValue ?? '';
              }
            }
          } catch (_) {
            // The profile is shown without the partner's address and phone.
          }
        }

        _userData = data;
        _userAvatar = _normalizeImage(data) ?? _userAvatar;

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKeyUser, jsonEncode(data));
        await _syncStoredAccount(prefs, data);
      }
    } catch (e) {
      _error = odooErrorMessage(
        e,
        fallback: 'Could not load your profile. Please try again.',
      );
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Rewrites `image_1920` in [data] as plain base64 text (or `false` when
  /// empty) and returns its decoded bytes, or null when there is no usable
  /// image.
  ///
  /// Odoo 20 reads a Binary field as `{content, size}` where 17-19 give the
  /// base64 string. Normalising here keeps the cached profile, the stored
  /// account image and every later `is String` check on one shape — and a
  /// profile cached by an older build (a dict, or its stringified form) heals
  /// on the next load instead of being re-saved as-is.
  Uint8List? _normalizeImage(Map<String, dynamic> data) {
    final base64Image = binaryToBase64(data['image_1920']);
    data['image_1920'] = base64Image ?? false;
    return decodeBinaryImage(base64Image);
  }

  /// Mirrors the fresh name and image into the saved-account entry of the
  /// active user, which is what the account switcher lists. Without this the
  /// switcher keeps showing whatever was captured at login.
  Future<void> _syncStoredAccount(
    SharedPreferences prefs,
    Map<String, dynamic> data,
  ) async {
    try {
      final raw = prefs.getString('loggedInAccounts');
      if (raw == null) return;
      final url = prefs.getString('url') ?? '';
      final db = prefs.getString('database') ?? '';
      final login = prefs.getString('userLogin') ?? '';
      final accounts = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();

      final name = data['name'];
      final img = binaryToBase64(data['image_1920']);
      var changed = false;
      for (final account in accounts) {
        if (account['url'] != url ||
            account['database'] != db ||
            account['userLogin'] != login) {
          continue;
        }
        if (name is String && name.isNotEmpty && account['userName'] != name) {
          account['userName'] = name;
          changed = true;
        }
        if (img != null && account['image'] != img) {
          account['image'] = img;
          changed = true;
        }
      }
      if (name is String && name.isNotEmpty) {
        await prefs.setString('userName', name);
      }
      if (changed) {
        await prefs.setString('loggedInAccounts', jsonEncode(accounts));
      }
    } catch (_) {
      // Only the account switcher shows the old name or photo.
    }
  }

  /// Odoo sends an empty value as the bool `false`, so the check has to be on
  /// the rendered text — comparing the raw value to `'false'` never matches a
  /// bool.
  String? _cleanServerText(dynamic value) {
    final text = value?.toString() ?? '';
    return text.isEmpty || text == 'false' ? null : text;
  }

  // ------------------------------------------------------------------ writes

  /// Applies profile edits, routing every field to the model that owns it.
  ///
  /// `name`/`email`/`website`/`function`/`image_1920` are self-owned by
  /// `res.users`. `phone`/`mobile` cannot be classified that way at all —
  /// which model owns them depends on this server's schema — so both are
  /// routed using their resolved field name. Everything else (the address)
  /// belongs to `res.partner`.
  Future<void> saveProfileEdits(Map<String, dynamic> changes) async {
    if (changes.isEmpty) return;

    final userUpdates = <String, dynamic>{};
    final partnerUpdates = <String, dynamic>{};
    final remaining = Map<String, dynamic>.from(changes);

    if (remaining.containsKey('mobile')) {
      final value = remaining.remove('mobile');
      await _getPartnerMobileFieldName();
      final resolvedField = _partnerMobileFieldNameCache;
      if (_mobileFieldModel == 'res.users' && resolvedField != null) {
        userUpdates[resolvedField] = value;
      } else {
        partnerUpdates['mobile'] = value;
      }
    }

    if (remaining.containsKey('phone')) {
      final value = remaining.remove('phone');
      final resolvedPhone = await _getPhoneFieldName();
      if (_phoneFieldModel == 'res.users' && resolvedPhone != null) {
        userUpdates[resolvedPhone] = value;
      } else if (resolvedPhone != null) {
        partnerUpdates[resolvedPhone] = value;
      }
    }

    // Only what Odoo marks as self-writeable on `res.users`: any user may
    // change these on their own user, but not `website` or `function` (a write
    // of those to res.users is refused for everyone but an administrator).
    // Those are the partner's own fields, which a user may write on their own
    // partner, so they go there with the address.
    const userOwned = {'name', 'email', 'image_1920', 'tz'};
    remaining.forEach((field, value) {
      if (userOwned.contains(field)) {
        userUpdates[field] = value;
      } else {
        partnerUpdates[field] = value;
      }
    });

    try {
      if (userUpdates.isNotEmpty) await _writeUserFields(userUpdates);
      if (partnerUpdates.isNotEmpty) await _writePartnerFields(partnerUpdates);
    } finally {
      // One refetch for the whole save rather than one per model — a refetch
      // between the two writes would paint a half-applied profile.
      await fetchUserProfile();
    }
  }

  Future<void> _writeUserFields(Map<String, dynamic> updates) async {
    final session = await CompanySessionManager.getCurrentSession();
    if (session == null || session.userId == null) {
      throw Exception('No active session');
    }
    await CompanySessionManager.callKwWithCompany({
      'model': 'res.users',
      'method': 'write',
      'args': [
        [session.userId],
        updates,
      ],
      'kwargs': {},
    });
  }

  Future<void> _writePartnerFields(Map<String, dynamic> updates) async {
    final partnerId = _userData?['partner_id'];
    if (partnerId == null || partnerId is! List || partnerId.isEmpty) {
      throw Exception('Partner ID not found');
    }
    final toSend = await _preparePartnerUpdatesForServer(
      _normalizePartnerUpdates(updates),
    );
    if (toSend.isEmpty) return;
    await CompanySessionManager.callKwWithCompany({
      'model': 'res.partner',
      'method': 'write',
      'args': [
        [partnerId[0]],
        toSend,
      ],
      'kwargs': {},
    });
  }

  Future<void> updateProfileImage(String base64Image) async {
    await _writeUserFields({'image_1920': base64Image});
    await fetchUserProfile();
  }

  /// Writes the address as one payload. Only the fields this server defines
  /// are sent, so a release missing one of them doesn't fail the whole write.
  Future<void> updateAddressFields(Map<String, dynamic> addressData) async {
    final partnerId = _userData?['partner_id'];
    if (partnerId == null || partnerId is! List || partnerId.isEmpty) {
      throw Exception('Partner ID not found');
    }

    final toSend = <String, dynamic>{};
    addressData.forEach((field, value) {
      if (isProfileFieldAvailable(field)) toSend[field] = value;
    });
    if (toSend.isEmpty) return;

    await CompanySessionManager.callKwWithCompany({
      'model': 'res.partner',
      'method': 'write',
      'args': [
        [partnerId[0]],
        toSend,
      ],
      'kwargs': {},
    });

    await fetchUserProfile();
  }

  /// Sets (or, with a null [companyId], clears) the partner's related
  /// company, then re-reads the profile so the row shows the stored value.
  Future<void> updateRelatedCompany(int? companyId) async {
    await _writePartnerFields({'parent_id': companyId ?? false});
    await fetchUserProfile();
  }

  // ------------------------------------------------------- reference data

  /// The timezones the server offers (`res.users.tz`), loaded once.
  List<Map<String, dynamic>>? _timezones;

  /// The timezones whose name contains [query], for the Timezone picker, as
  /// `{id: code, name: label}`. An unreachable server still answers with the
  /// short list [SettingService] falls back on.
  Future<List<Map<String, dynamic>>> searchTimezones(String query) async {
    final all = _timezones ??= await SettingService().fetchTimezones();
    final needle = query.trim().toLowerCase();
    // The list is some six hundred long: the picker shows the first hundred and
    // the search narrows it.
    return [
      for (final zone in all)
        if (needle.isEmpty ||
            '${zone['name']}'.toLowerCase().contains(needle) ||
            '${zone['code']}'.toLowerCase().contains(needle))
          {'id': zone['code'], 'name': zone['name']},
    ].take(100).toList();
  }

  /// The label of timezone [code], or [code] itself while the list is unknown.
  String timezoneLabel(String code) {
    for (final zone in _timezones ?? const <Map<String, dynamic>>[]) {
      if (zone['code'] == code) return '${zone['name']}';
    }
    return code;
  }

  /// Sets the user's timezone, then re-reads the profile so the row shows the
  /// stored value. The session's own copy (what the lists read) follows.
  Future<void> updateTimezone(String code) async {
    await _writeUserFields({'tz': code});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('userTimezone', code);
    await fetchUserProfile();
  }

  /// Company partners whose name matches [query], for the Related Company
  /// picker. A failed search answers with an empty list rather than throwing,
  /// so the picker shows "No companies found" instead of breaking.
  Future<List<Map<String, dynamic>>> searchCompanies(String query) async {
    try {
      final domain = [
        ['is_company', '=', true],
        if (query.trim().isNotEmpty) ['name', 'ilike', query.trim()],
      ];
      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'res.partner',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': ['id', 'name'],
          'limit': 20,
          'order': 'name asc',
        },
      });
      return List<Map<String, dynamic>>.from(response);
    } catch (_) {
      return [];
    }
  }

  Future<void> loadCountries() async {
    _isLoadingCountries = true;
    notifyListeners();
    try {
      _countries = await fetchCountries();
    } catch (_) {
    } finally {
      _isLoadingCountries = false;
      notifyListeners();
    }
  }

  Future<List<Map<String, dynamic>>> fetchCountries() async {
    final result = await CompanySessionManager.callKwWithCompany({
      'model': 'res.country',
      'method': 'search_read',
      'args': [],
      'kwargs': {
        'fields': ['id', 'name', 'code'],
        'order': 'name ASC',
      },
    });
    return result is List ? result.cast<Map<String, dynamic>>() : [];
  }

  Future<void> loadStates(int countryId) async {
    _isLoadingStates = true;
    notifyListeners();
    try {
      _states = await fetchStates(countryId);
    } catch (_) {
    } finally {
      _isLoadingStates = false;
      notifyListeners();
    }
  }

  Future<List<Map<String, dynamic>>> fetchStates(int countryId) async {
    final result = await CompanySessionManager.callKwWithCompany({
      'model': 'res.country.state',
      'method': 'search_read',
      'args': [
        [
          ['country_id', '=', countryId],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'name', 'code'],
        'order': 'name ASC',
      },
    });
    return result is List ? result.cast<Map<String, dynamic>>() : [];
  }

  String formatAddress(Map<String, dynamic> data) {
    bool has(String key) =>
        data[key] != null &&
        data[key].toString().isNotEmpty &&
        data[key].toString().toLowerCase() != 'false';

    final parts = [
      if (has('street')) data['street'],
      if (has('street2')) data['street2'],
      if (has('city')) data['city'],
      if (data['state_id'] is List &&
          (data['state_id'] as List).length > 1 &&
          data['state_id'][1] != null &&
          data['state_id'][1].toString().isNotEmpty &&
          data['state_id'][1].toString().toLowerCase() != 'false')
        data['state_id'][1],
      if (has('zip')) data['zip'],
      if (data['country_id'] is List &&
          (data['country_id'] as List).length > 1 &&
          data['country_id'][1] != null &&
          data['country_id'][1].toString().isNotEmpty &&
          data['country_id'][1].toString().toLowerCase() != 'false')
        data['country_id'][1],
    ];
    return parts.isNotEmpty ? parts.join(', ') : 'No address set';
  }

  void clearStates() {
    _states = [];
    notifyListeners();
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }
}
