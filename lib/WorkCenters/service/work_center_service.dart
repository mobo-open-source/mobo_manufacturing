import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../../BoM/model/bom_models.dart';
import '../../MO/pages/MoForm/service/mo_production_service.dart' show OdooCall;
import '../../core/company/services/connectivity_service.dart';
import '../../core/company/session/company_session_manager.dart';
import '../../shared/services/group_service.dart';
import '../model/work_center_models.dart';
import 'work_center_payload.dart';
import 'work_center_schema.dart';

/// What the signed-in user may do, mirroring the `groups="…"` of Odoo's work
/// center views.
class WorkCenterCapabilities {
  /// `mrp.group_mrp_manager` — the only group allowed to create, change or
  /// delete a work center. A plain manufacturing user may only read.
  final bool canManage;

  /// `base.group_multi_company` — the company of the work center.
  final bool isMultiCompany;

  const WorkCenterCapabilities({
    this.canManage = false,
    this.isMultiCompany = false,
  });
}

/// Every Odoo call of the Work Centers feature, written once for Odoo 17 to 20.
///
/// Where a field differs (see [WorkCenterSchema]) the service asks the server
/// instead of comparing version numbers. Every call fails at once, with a
/// message a person can act on, when the device is offline, and gives up after
/// [defaultReadTimeout] / [defaultWriteTimeout] rather than leaving a spinner
/// on screen for as long as a half-open connection lasts.
class WorkCenterService {
  /// Rows per page of the list, as in the other lists.
  static const int pageSize = 40;

  static const Duration defaultReadTimeout = Duration(seconds: 30);
  static const Duration defaultWriteTimeout = Duration(seconds: 60);

  /// How many suggestions a picker shows.
  static const int pickerLimit = 20;

  /// Tags offered in the filter sheet.
  static const int tagLimit = 80;

  /// Probed schemas, one per server + database. Holds the *future*, so two
  /// screens asking at once share one probe, and a failed probe is dropped so
  /// the next call tries again.
  static final Map<String, Future<WorkCenterSchema>> _schemas = {};

  /// Forgets every probed schema — called when the active account changes,
  /// since the next account may live on a server of another version.
  static void clearCache() => _schemas.clear();

  final OdooCall _call;
  final Future<void> Function() _ensureOnline;
  final Future<String> Function() _serverKey;
  final Future<bool> Function(String group) _inGroup;
  final Future<int?> Function() _activeCompany;
  final Duration _readTimeout;
  final Duration _writeTimeout;

  WorkCenterService({
    OdooCall? call,
    Future<void> Function()? ensureOnline,
    Future<String> Function()? serverKey,
    Future<bool> Function(String group)? inGroup,
    Future<int?> Function()? activeCompany,
    Duration? readTimeout,
    Duration? writeTimeout,
  }) : _readTimeout = readTimeout ?? defaultReadTimeout,
       _writeTimeout = writeTimeout ?? defaultWriteTimeout,
       _call =
           call ??
           ((payload) => CompanySessionManager.callKwWithCompany(payload)),
       _ensureOnline = ensureOnline ?? _requireNetwork,
       _serverKey = serverKey ?? _currentServerKey,
       _inGroup = inGroup ?? ((group) => GroupService.has(group)),
       _activeCompany = activeCompany ?? _currentCompany;

  /// Throws [NoInternetException] while the device has no connection at all.
  static Future<void> _requireNetwork() async {
    bool online;
    try {
      online = await ConnectivityService.instance.isNetworkAvailable();
    } catch (_) {
      // No connectivity plugin (a desktop build, a test): let the request
      // decide instead of refusing to try.
      return;
    }
    if (!online) {
      throw NoInternetException(
        'No internet connection. Please check your network and try again.',
      );
    }
  }

  static Future<int?> _currentCompany() async {
    final session = await CompanySessionManager.getCurrentSession();
    return session?.companyId;
  }

  static Future<String> _currentServerKey() async {
    final prefs = await SharedPreferences.getInstance();
    return '${prefs.getString('url') ?? ''}|${prefs.getString('database') ?? ''}';
  }

  /// One guarded call to Odoo.
  Future<dynamic> _rpc(
    String model,
    String method,
    List<dynamic> args, {
    Map<String, dynamic> kwargs = const {},
    bool write = false,
  }) async {
    await _ensureOnline();
    final request = _call({
      'model': model,
      'method': method,
      'args': args,
      'kwargs': kwargs,
    });
    try {
      return await request.timeout(write ? _writeTimeout : _readTimeout);
    } on TimeoutException {
      if (!write) rethrow;
      // A write that timed out may still have gone through, so retrying it
      // blindly could create the record twice.
      throw const WorkCenterException(
        'The server took too long to answer. The change may already have been '
        'saved — refresh the list before trying again.',
      );
    }
  }

  // ───────────────────────────── schema ─────────────────────────────

  /// What the connected server's work center looks like (cached).
  Future<WorkCenterSchema> schema() async {
    final key = await _serverKey();
    final cached = _schemas[key];
    if (cached != null) return cached;

    final probe = _probeSchema();
    _schemas[key] = probe;
    try {
      return await probe;
    } catch (_) {
      _schemas.remove(key);
      rethrow;
    }
  }

  Future<WorkCenterSchema> _probeSchema() async {
    Future<Map<String, dynamic>> fieldsOf(String model) async {
      final response = await _rpc(model, 'fields_get', [
        <String>[],
        ['type', 'string', 'required'],
      ]);
      if (response is! Map) {
        throw const WorkCenterException(
          'The server did not describe the work centers.',
        );
      }
      return response.map((key, value) => MapEntry(key.toString(), value));
    }

    final results = await Future.wait([
      fieldsOf('mrp.workcenter'),
      // A server without product capacities answers an error for the model:
      // the work center is still usable, only without that tab.
      fieldsOf(
        'mrp.workcenter.capacity',
      ).catchError((Object _) => <String, dynamic>{}),
    ]);
    return WorkCenterSchema.fromFieldsGet(
      workcenter: results[0],
      capacity: results[1],
    );
  }

  /// What the user may do, from their Odoo groups. Each answer fails open (see
  /// [GroupService.has]): showing a button the server then refuses is better
  /// than hiding one the user is entitled to.
  Future<WorkCenterCapabilities> capabilities() async {
    final answers = await Future.wait([
      _inGroup('mrp.group_mrp_manager'),
      _inGroup('base.group_multi_company'),
    ]);
    return WorkCenterCapabilities(
      canManage: answers[0],
      isMultiCompany: answers[1],
    );
  }

  // ───────────────────────────── list ─────────────────────────────

  /// The domain of the list, after Odoo's own search view: [search] matches the
  /// name or the code, [states] (`normal`, `done`, `blocked`) and [tagIds] are
  /// alternatives within their group, and archived records are left out unless
  /// [archivedOnly] asks for them.
  static List<dynamic> listDomain({
    String? search,
    List<String> states = const [],
    List<int> tagIds = const [],
    bool archivedOnly = false,
  }) {
    final domain = <dynamic>[];

    final term = search?.trim() ?? '';
    if (term.isNotEmpty) {
      domain
        ..add('|')
        ..add(['name', 'ilike', term])
        ..add(['code', 'ilike', term]);
    }
    if (states.isNotEmpty) domain.add(['working_state', 'in', states]);
    if (tagIds.isNotEmpty) domain.add(['tag_ids', 'in', tagIds]);

    // A domain that mentions `active` also turns off Odoo's own hiding of
    // archived records, which is what shows them.
    if (archivedOnly) domain.add(['active', '=', false]);
    return domain;
  }

  /// How the list is ordered. Grouping orders by the group, so the rows of a
  /// group are contiguous across pages instead of scattered over them.
  static String listOrder(String? groupBy) {
    switch (groupBy) {
      case 'state':
        return 'working_state, sequence, id';
      case 'company':
        return 'company_id, sequence, id';
      default:
        return 'sequence, id';
    }
  }

  /// One page of the work centers, with the total behind the filters.
  Future<WorkCenterPage> loadWorkCenters({
    int page = 0,
    String? search,
    List<String> states = const [],
    List<int> tagIds = const [],
    bool archivedOnly = false,
    String? groupBy,
  }) async {
    final schema = await this.schema();
    final domain = listDomain(
      search: search,
      states: states,
      tagIds: tagIds,
      archivedOnly: archivedOnly,
    );

    final results = await Future.wait([
      _rpc(
        'mrp.workcenter',
        'search_read',
        [domain],
        kwargs: {
          'fields': schema.listFields,
          'limit': pageSize,
          'offset': page * pageSize,
          'order': listOrder(groupBy),
        },
      ),
      _rpc('mrp.workcenter', 'search_count', [domain]),
    ]);

    final rows = [
      for (final row in odooRows(results[0]))
        if (WorkCenterItem.fromJson(row) case final item?) item,
    ];
    final tags = await _tagsById({for (final row in rows) ...row.tagIds});
    final total = results[1];
    return WorkCenterPage([
      for (final row in rows) row.withTags(tags),
    ], total is int ? total : 0);
  }

  /// The names of [ids], one request for all of them.
  Future<Map<int, WorkCenterTag>> _tagsById(Set<int> ids) async {
    if (ids.isEmpty) return const {};
    final rows = await _rpc('mrp.workcenter.tag', 'read', [
      ids.toList(),
      ['name', 'color'],
    ]);
    return {
      for (final row in odooRows(rows))
        if (odooId(row['id']) case final id?)
          id: WorkCenterTag(
            id,
            odooText(row['name']),
            color: odooInt(row['color']),
          ),
    };
  }

  /// The tags the filter sheet offers.
  Future<List<WorkCenterTag>> allTags() async {
    final rows = await _rpc(
      'mrp.workcenter.tag',
      'search_read',
      [<dynamic>[]],
      kwargs: {
        'fields': ['name', 'color'],
        'order': 'name',
        'limit': tagLimit,
      },
    );
    return [
      for (final row in odooRows(rows))
        if (odooId(row['id']) case final id?)
          WorkCenterTag(
            id,
            odooText(row['name']),
            color: odooInt(row['color']),
          ),
    ];
  }

  // ──────────────────────────── detail ────────────────────────────

  /// One whole work center, or null when it is not there any more (or not
  /// visible to the user, e.g. it belongs to a company they have not enabled).
  Future<WorkCenterDetail?> loadDetail(int id) async {
    final schema = await this.schema();

    final header = await _rpc(
      'mrp.workcenter',
      'search_read',
      [
        [
          ['id', '=', id],
          // `active in [True, False]` so an archived work center opens too.
          [
            'active',
            'in',
            [true, false],
          ],
        ],
      ],
      kwargs: {'fields': schema.detailFields, 'limit': 1},
    );
    final row = odooFirstRow(header);
    if (row == null) return null;

    final tagIds = _ids(row['tag_ids']);
    final alternativeIds = _ids(row['alternative_workcenter_ids']);

    // Started together, read one by one: `Future.wait` reports the first
    // failure itself, and the answers keep their own types.
    final tagsRequest = _tagsById(tagIds.toSet());
    final alternativesRequest = alternativeIds.isEmpty
        ? Future<dynamic>.value(<dynamic>[])
        : _rpc('mrp.workcenter', 'read', [
            alternativeIds,
            ['display_name'],
          ]);
    final capacitiesRequest = schema.hasCapacities
        ? _rpc(
            'mrp.workcenter.capacity',
            'search_read',
            [
              [
                ['workcenter_id', '=', id],
              ],
            ],
            kwargs: {'fields': schema.capacityReadFields, 'order': 'id'},
          )
        : Future<dynamic>.value(<dynamic>[]);
    await Future.wait<Object?>([
      tagsRequest,
      alternativesRequest,
      capacitiesRequest,
    ]);

    final tags = await tagsRequest;
    return WorkCenterDetail.fromJson(
      row,
      tags: [
        for (final id in tagIds)
          if (tags[id] case final tag?) tag,
      ],
      alternatives: [
        for (final other in odooRows(await alternativesRequest))
          if (odooId(other['id']) case final id?)
            BomChoice(id, odooText(other['display_name'])),
      ],
      capacities: [
        for (final capacity in odooRows(await capacitiesRequest))
          if (WorkCenterCapacity.fromJson(capacity) case final c?) c,
      ],
    );
  }

  static List<int> _ids(dynamic value) => [
    if (value is List)
      for (final id in value)
        if (id is int) id,
  ];

  // ─────────────────────────── pickers ───────────────────────────

  /// The company part of a picker's domain, as Odoo's `check_company` does.
  static List<dynamic> companyDomain(int? companyId) => companyId == null
      ? [
          ['company_id', '=', false],
        ]
      : [
          '|',
          ['company_id', '=', false],
          ['company_id', '=', companyId],
        ];

  /// The working hours (`resource.calendar`) a work center may follow.
  Future<List<BomChoice>> searchCalendars(String query, {int? companyId}) =>
      _choices('resource.calendar', query, companyDomain(companyId));

  /// Other work centers, for the alternatives. A work center cannot be an
  /// alternative of itself, so [excludeId] is left out.
  Future<List<BomChoice>> searchAlternatives(
    String query, {
    int? companyId,
    int? excludeId,
  }) => _choices('mrp.workcenter', query, [
    ...companyDomain(companyId),
    if (excludeId != null) ['id', '!=', excludeId],
  ]);

  /// The work centers the form's alternatives field lists to choose from: a
  /// shop floor has a handful, so they are all offered rather than searched.
  Future<List<BomChoice>> alternativeChoices({
    int? companyId,
    int? excludeId,
  }) => _choices('mrp.workcenter', '', [
    ...companyDomain(companyId),
    if (excludeId != null) ['id', '!=', excludeId],
  ], limit: tagLimit);

  /// The tags to put on a work center.
  Future<List<WorkCenterTag>> searchTags(String query) async {
    final rows = await _rpc(
      'mrp.workcenter.tag',
      'search_read',
      [
        [
          if (query.trim().isNotEmpty) ['name', 'ilike', query.trim()],
        ],
      ],
      kwargs: {
        'fields': ['name', 'color'],
        'order': 'name',
        'limit': pickerLimit,
      },
    );
    return [
      for (final row in odooRows(rows))
        if (odooId(row['id']) case final id?)
          WorkCenterTag(
            id,
            odooText(row['name']),
            color: odooInt(row['color']),
          ),
    ];
  }

  /// The companies the user may put a work center on.
  Future<List<BomChoice>> searchCompanies(String query) =>
      _choices('res.company', query, const []);

  /// Products for a capacity: `product.product` records found like Odoo's own
  /// dropdown does (`name_search`), each with its unit of measure.
  Future<List<BomProductOption>> searchProducts(
    String query, {
    int? companyId,
  }) async {
    final found = await _rpc('product.product', 'name_search', [
      query.trim(),
      [
        // Odoo 18 added `combo` products, which are never made.
        ['type', '!=', 'combo'],
        ...companyDomain(companyId),
      ],
      'ilike',
      pickerLimit,
    ]);
    final hits = _hits(found);
    if (hits.isEmpty) return const [];

    final details = await _rpc('product.product', 'read', [
      [for (final hit in hits) hit.id],
      ['uom_id', 'product_tmpl_id'],
    ]);
    final byId = <int, Map<String, dynamic>>{
      for (final row in odooRows(details))
        if (odooId(row['id']) case final int id) id: row,
    };
    return [
      for (final hit in hits)
        BomProductOption.fromJson({
          ...?byId[hit.id],
          'id': hit.id,
          'display_name': hit.name,
        }),
    ];
  }

  /// `name_search` takes its arguments positionally: Odoo 20 renamed `args`
  /// to `domain`.
  Future<List<BomChoice>> _choices(
    String model,
    String query,
    List<dynamic> domain, {
    int limit = pickerLimit,
  }) async {
    final found = await _rpc(model, 'name_search', [
      query.trim(),
      domain,
      'ilike',
      limit,
    ]);
    return _hits(found);
  }

  /// The `[id, name]` pairs of a `name_search` answer; anything else is
  /// skipped rather than cast.
  static List<BomChoice> _hits(dynamic found) => found is List
      ? [
          for (final hit in found)
            if (hit case [final int id, final Object? name, ...])
              BomChoice(id, '$name'),
        ]
      : const [];

  /// A record id from an answer that is the id itself or a list holding it —
  /// what `create` and `copy` return depending on the Odoo version.
  static int? _idFrom(dynamic answer) {
    if (answer is int) return answer;
    if (answer is List && answer.isNotEmpty) {
      final first = answer.first;
      if (first is int) return first;
    }
    return null;
  }

  /// The company a new work center belongs to unless told otherwise: the one
  /// selected in the app's company switcher.
  Future<int?> defaultCompanyId() => _activeCompany();

  /// What Odoo itself fills a new work center with (`default_get`): its working
  /// hours above all, which depend on the company. Best effort — a draft with
  /// the form's own defaults is better than no form.
  Future<WorkCenterDraft> newDraft() async {
    final schema = await this.schema();
    final draft = WorkCenterDraft(companyId: await defaultCompanyId());

    try {
      final defaults = await _rpc('mrp.workcenter', 'default_get', [
        schema.only(schema.fields, [
          'resource_calendar_id',
          'time_efficiency',
          'oee_target',
          'default_capacity',
        ]),
      ]);
      if (defaults is Map) {
        final calendar = many2oneId(defaults['resource_calendar_id']);
        if (calendar != null) {
          draft.calendarId = calendar;
          final rows = await _rpc('resource.calendar', 'read', [
            [calendar],
            ['display_name'],
          ]);
          draft.calendarName = odooText(odooFirstRow(rows)?['display_name']);
        }
        final efficiency = defaults['time_efficiency'];
        if (efficiency is num && efficiency > 0) {
          draft.timeEfficiency = efficiency.toDouble();
        }
        final target = defaults['oee_target'];
        if (target is num) draft.oeeTarget = target.toDouble();
        final capacity = defaults['default_capacity'];
        if (capacity is num && capacity > 0) {
          draft.defaultCapacity = capacity.toDouble();
        }
      }
    } catch (error) {
      // Offline fails here too, and then the form cannot be opened anyway.
      if (error is NoInternetException) rethrow;
    }
    return draft;
  }

  // ───────────────────────────── writes ─────────────────────────────

  /// Creates the work center and returns its id.
  Future<int> create(WorkCenterDraft draft) async {
    final schema = await this.schema();
    final id = await _rpc('mrp.workcenter', 'create', [
      WorkCenterPayload.create(draft, schema),
    ], write: true);
    final created = _idFrom(id);
    if (created != null) return created;
    throw const WorkCenterException(
      'The server did not confirm the work center was created.',
    );
  }

  /// Saves what changed between [original] and [edited]; does nothing when
  /// nothing did.
  Future<void> update(
    int id,
    WorkCenterDetail original,
    WorkCenterDraft edited,
  ) async {
    final schema = await this.schema();
    final values = WorkCenterPayload.update(original, edited, schema);
    if (values.isEmpty) return;
    await _rpc('mrp.workcenter', 'write', [
      [id],
      values,
    ], write: true);
  }

  Future<void> archive(int id) => _rpc('mrp.workcenter', 'action_archive', [
    [id],
  ], write: true);

  Future<void> unarchive(int id) => _rpc('mrp.workcenter', 'action_unarchive', [
    [id],
  ], write: true);

  /// Deletes the work center. Odoo refuses while work orders still use it, with
  /// a message that says so.
  Future<void> delete(int id) => _rpc('mrp.workcenter', 'unlink', [
    [id],
  ], write: true);

  /// Duplicates the work center and returns the copy's id.
  Future<int> duplicate(int id) async {
    final copy = await _rpc('mrp.workcenter', 'copy', [
      [id],
    ], write: true);
    final duplicate = _idFrom(copy);
    if (duplicate != null) return duplicate;
    throw const WorkCenterException(
      'The server did not confirm the work center was duplicated.',
    );
  }
}
