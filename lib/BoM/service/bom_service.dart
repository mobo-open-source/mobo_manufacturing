import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../../MO/pages/MoForm/service/mo_production_service.dart' show OdooCall;
import '../../core/company/services/connectivity_service.dart';
import '../../core/company/session/company_session_manager.dart';
import '../../shared/services/group_service.dart';
import '../model/bom_models.dart';
import 'bom_payload.dart';
import 'bom_schema.dart';

/// A failure whose message is already fit for the screen.
class BomException implements Exception {
  final String message;

  const BomException(this.message);

  /// Just the message, so `odooErrorMessage` shows it as written.
  @override
  String toString() => message;
}

/// What the signed-in user may do on this server, mirroring the `groups="…"`
/// of Odoo's own bill of materials views.
class BomCapabilities {
  /// `mrp.group_mrp_manager` — the only group allowed to create, change or
  /// delete a bill of materials. A plain manufacturing user may only read.
  final bool canManage;

  /// `mrp.group_mrp_routings` — the Operations tab (Work Orders setting).
  final bool hasRoutings;

  /// `mrp.group_mrp_byproducts` — the By-products tab.
  final bool hasByproducts;

  /// `product.group_product_variant` — a bill of materials limited to one
  /// variant.
  final bool hasVariants;

  /// `stock.group_adv_location` — the operation type of the bill of materials.
  final bool hasOperationTypes;

  /// `base.group_multi_company` — the company of the bill of materials.
  final bool isMultiCompany;

  const BomCapabilities({
    this.canManage = false,
    this.hasRoutings = false,
    this.hasByproducts = false,
    this.hasVariants = false,
    this.hasOperationTypes = false,
    this.isMultiCompany = false,
  });
}

/// Every Odoo call of the Bill of Materials feature.
///
/// Written once for Odoo 17 to 20. Where a field or a behaviour differs, the
/// service asks the server (see [BomSchema]) instead of comparing version
/// numbers, so a server in between — a `19.5` alpha — still gets the names it
/// understands.
///
/// Every call is guarded the same way: it fails at once, with a message a
/// person can act on, when the device is offline, and it gives up after
/// [defaultReadTimeout] / [defaultWriteTimeout] rather than leaving a spinner
/// on screen for as long as a half-open connection lasts.
class BomService {
  /// Rows per page of the list, as in the other lists.
  static const int pageSize = 40;

  static const Duration defaultReadTimeout = Duration(seconds: 30);
  static const Duration defaultWriteTimeout = Duration(seconds: 60);

  /// How many suggestions a picker shows.
  static const int pickerLimit = 20;

  /// Probed schemas, one per server + database.
  ///
  /// Holds the *future*, so two screens asking at the same moment share one
  /// probe, and a failed probe is dropped so the next call tries again.
  static final Map<String, Future<BomSchema>> _schemas = {};

  /// What the signed-in user was last found allowed to do.
  ///
  /// The list page is built again every time its tab is opened and asks the
  /// server again; starting from this instead of "nothing allowed" keeps the
  /// create button and the company line of each card where they were, instead
  /// of popping in a moment after every tab switch.
  static BomCapabilities? lastCapabilities;

  /// Forgets every probed schema and answer — called when the active account
  /// changes, since the next account may live on a server of another version
  /// and have other rights.
  static void clearCache() {
    _schemas.clear();
    lastCapabilities = null;
  }

  final OdooCall _call;
  final Future<void> Function() _ensureOnline;
  final Future<String> Function() _serverKey;
  final Future<bool> Function(String group) _inGroup;
  final Future<int?> Function() _activeCompany;
  final Duration _readTimeout;
  final Duration _writeTimeout;

  BomService({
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
  ///
  /// Only the cheap, local check: whether the *internet* is reachable is left
  /// to the request itself, because a private Odoo server on the company
  /// network is perfectly usable without it.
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
      throw const BomException(
        'The server took too long to answer. The change may already have been '
        'saved — refresh the list before trying again.',
      );
    }
  }

  // ───────────────────────────── schema ─────────────────────────────

  /// What the connected server's bill of materials looks like (cached).
  Future<BomSchema> schema() async {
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

  Future<BomSchema> _probeSchema() async {
    Future<Map<String, dynamic>> fieldsOf(String model) async {
      final response = await _rpc(model, 'fields_get', [
        <String>[],
        ['type', 'string', 'selection'],
      ]);
      if (response is! Map) {
        throw const BomException(
          'The server did not describe the bill of materials.',
        );
      }
      return response.map((key, value) => MapEntry(key.toString(), value));
    }

    final results = await Future.wait([
      fieldsOf('mrp.bom'),
      fieldsOf('mrp.bom.line'),
      fieldsOf('mrp.bom.byproduct'),
      fieldsOf('mrp.routing.workcenter'),
      fieldsOf('uom.uom'),
      fieldsOf('product.template'),
    ]);

    return BomSchema.fromFieldsGet(
      bom: results[0],
      line: results[1],
      byproduct: results[2],
      operation: results[3],
      uom: results[4],
      template: results[5],
    );
  }

  /// What the user may do, from their Odoo groups.
  ///
  /// Each answer fails open (see [GroupService.has]): showing a button the
  /// server then refuses is better than hiding one the user is entitled to.
  Future<BomCapabilities> capabilities() async {
    final answers = await Future.wait([
      _inGroup('mrp.group_mrp_manager'),
      _inGroup('mrp.group_mrp_routings'),
      _inGroup('mrp.group_mrp_byproducts'),
      _inGroup('product.group_product_variant'),
      _inGroup('stock.group_adv_location'),
      _inGroup('base.group_multi_company'),
    ]);
    final capabilities = BomCapabilities(
      canManage: answers[0],
      hasRoutings: answers[1],
      hasByproducts: answers[2],
      hasVariants: answers[3],
      hasOperationTypes: answers[4],
      isMultiCompany: answers[5],
    );
    lastCapabilities = capabilities;
    return capabilities;
  }

  /// Whether the user may create, change and delete bills of materials.
  Future<bool> canManage() => _inGroup('mrp.group_mrp_manager');

  // ───────────────────────────── list ─────────────────────────────

  /// The domain of the list: Odoo's own search view (`view_mrp_bom_filter`).
  ///
  /// [search] matches the reference, the product or a component — the three
  /// fields its search box offers. [types] are alternatives, like the
  /// *Manufacturing* / *Kit* filters it puts in one group. Archived records are
  /// left out unless [archivedOnly] asks for them.
  static List<dynamic> listDomain({
    String? search,
    List<String> types = const [],
    bool archivedOnly = false,
  }) {
    final domain = <dynamic>[];

    final term = search?.trim() ?? '';
    if (term.isNotEmpty) {
      domain
        ..add('|')
        ..add('|')
        ..add(['code', 'ilike', term])
        ..add(['product_tmpl_id', 'ilike', term])
        ..add(['bom_line_ids', 'ilike', term]);
    }

    if (types.isNotEmpty) domain.add(['type', 'in', types]);

    // A domain that mentions `active` also turns off Odoo's own hiding of
    // archived records, which is what shows them.
    if (archivedOnly) domain.add(['active', '=', false]);

    return domain;
  }

  /// How the list is ordered. Grouping orders by the group, so the rows of a
  /// group are contiguous across pages instead of scattered over them.
  static String listOrder(String? groupBy, BomSchema schema) {
    switch (groupBy) {
      case 'product':
        return 'product_tmpl_id, sequence, id';
      case 'type':
        return 'type, sequence, id';
      case 'uom':
        return '${schema.bomUom}, sequence, id';
      default:
        return 'sequence, id';
    }
  }

  /// The field a grouping puts the bills of materials together by, null when
  /// the list is not grouped.
  static String? groupField(String? groupBy, BomSchema schema) {
    switch (groupBy) {
      case 'product':
        return 'product_tmpl_id';
      case 'type':
        return 'type';
      case 'uom':
        return schema.bomUom;
      default:
        return null;
    }
  }

  /// What a group is told apart by: the record behind a reference (two
  /// products with one name are two groups) or the plain value, and null for
  /// the bills of materials that have none.
  static Object? groupKey(dynamic value) {
    if (value is List) return value.isEmpty ? null : value.first;
    return value == false ? null : value;
  }

  /// One page of the bills of materials, with the total behind the filters.
  ///
  /// A grouped list is paged and counted by its groups, as Odoo's pager is:
  /// "1-9 / 9" is nine products, however many bills of materials they hold.
  Future<BomPage> loadBoms({
    int page = 0,
    String? search,
    List<String> types = const [],
    bool archivedOnly = false,
    String? groupBy,
  }) async {
    final schema = await this.schema();
    final domain = listDomain(
      search: search,
      types: types,
      archivedOnly: archivedOnly,
    );

    final field = groupField(groupBy, schema);
    if (field != null) {
      return _loadGroupedPage(
        schema,
        domain,
        field,
        listOrder(groupBy, schema),
        page,
      );
    }

    final results = await Future.wait([
      _rpc(
        'mrp.bom',
        'search_read',
        [domain],
        kwargs: {
          'fields': schema.listFields,
          'limit': pageSize,
          'offset': page * pageSize,
          'order': listOrder(groupBy, schema),
        },
      ),
      _rpc('mrp.bom', 'search_count', [domain]),
    ]);

    final total = results[1];
    return BomPage(
      odooRows(results[0]).map(BomItem.fromJson).toList(),
      total is int ? total : 0,
    );
  }

  /// A page of [pageSize] groups: the bills of materials of those groups, and
  /// the number of groups behind the filters.
  ///
  /// The groups are found from the group field of every match, in the order of
  /// the list, rather than with `read_group`: its arguments and its answer
  /// changed in Odoo 19, and one field of each row is cheap.
  Future<BomPage> _loadGroupedPage(
    BomSchema schema,
    List<dynamic> domain,
    String field,
    String order,
    int page,
  ) async {
    final matches = odooRows(
      await _rpc(
        'mrp.bom',
        'search_read',
        [domain],
        kwargs: {
          'fields': [field],
          'order': order,
        },
      ),
    );

    // In the order the server sorted them: a group is first met where it starts.
    final idsByGroup = <Object?, List<int>>{};
    for (final row in matches) {
      final id = odooId(row['id']);
      if (id == null) continue;
      idsByGroup.putIfAbsent(groupKey(row[field]), () => []).add(id);
    }

    final groups = idsByGroup.values.toList();
    final ids = [
      for (final group in groups.skip(page * pageSize).take(pageSize)) ...group,
    ];
    if (ids.isEmpty) return BomPage(const [], groups.length);

    // The same domain, so an archived-only list still finds its records.
    final rows = await _rpc(
      'mrp.bom',
      'search_read',
      [
        [
          ...domain,
          ['id', 'in', ids],
        ],
      ],
      kwargs: {'fields': schema.listFields, 'order': order},
    );
    return BomPage(
      odooRows(rows).map(BomItem.fromJson).toList(),
      groups.length,
    );
  }

  // ──────────────────────────── detail ────────────────────────────

  /// One whole bill of materials, or null when it is not there any more (or not
  /// visible to the user, e.g. it belongs to a company they have not enabled).
  Future<BomDetail?> loadDetail(int id) async {
    final schema = await this.schema();

    Future<dynamic> rows(
      String model,
      List<String> fields,
      List<dynamic> domain,
    ) => _rpc(
      model,
      'search_read',
      [domain],
      kwargs: {'fields': fields, 'order': 'sequence, id'},
    );

    final lineDomain = [
      ['bom_id', '=', id],
    ];
    final results = await Future.wait([
      // `active in [True, False]` so an archived bill of materials opens too.
      rows('mrp.bom', schema.detailFields, [
        ['id', '=', id],
        [
          'active',
          'in',
          [true, false],
        ],
      ]),
      rows('mrp.bom.line', schema.lineReadFields, lineDomain),
      rows('mrp.bom.byproduct', schema.byproductReadFields, lineDomain),
      rows('mrp.routing.workcenter', schema.operationReadFields, lineDomain),
    ]);

    final row = odooFirstRow(results[0]);
    if (row == null) return null;

    var operations = results[3];
    // Archiving a BoM archives its operations with it, and the search above
    // hides archived records: an archived BoM would show none.
    if (row['active'] == false) {
      operations = await rows(
        'mrp.routing.workcenter',
        schema.operationReadFields,
        [
          ['bom_id', '=', id],
          [
            'active',
            'in',
            [true, false],
          ],
        ],
      );
    }

    return BomDetail.fromJson(
      row,
      components: odooRows(results[1]).map(BomComponent.fromJson).toList(),
      byproducts: odooRows(results[2]).map(BomByproduct.fromJson).toList(),
      operations: odooRows(operations).map(BomOperation.fromJson).toList(),
    );
  }

  // ─────────────────────────── pickers ───────────────────────────

  /// The company part of a picker's domain, as Odoo's `check_company` does: a
  /// record of another company cannot be put on a bill of materials. With no
  /// [companyId] (a BoM visible to all companies) only records that belong to
  /// no company qualify.
  static List<dynamic> companyDomain(int? companyId) => companyId == null
      ? [
          ['company_id', '=', false],
        ]
      : [
          '|',
          ['company_id', '=', false],
          ['company_id', '=', companyId],
        ];

  /// The product types a finished product may have.
  ///
  /// Odoo 17 had a `product` type (storable) next to `consu`; 18 folded it
  /// into `consu` + `is_storable`. 17 is told apart by `detailed_type`, which
  /// only it has.
  static List<dynamic> finishedProductDomain(BomSchema schema) =>
      schema.templateFields.contains('detailed_type')
      ? [
          'type',
          'in',
          ['product', 'consu'],
        ]
      : ['type', '=', 'consu'];

  /// Products to make: `product.template` records, found like Odoo's own
  /// dropdown does (`name_search`, which also matches the internal reference).
  Future<List<BomProductOption>> searchProducts(
    String query, {
    int? companyId,
  }) async {
    final schema = await this.schema();
    return _namedSearch('product.template', query, [
      finishedProductDomain(schema),
      ...companyDomain(companyId),
    ], isTemplate: true);
  }

  /// The variants of one product, for a bill of materials limited to one.
  Future<List<BomProductOption>> searchVariants(int templateId, String query) {
    return _namedSearch('product.product', query, [
      ['product_tmpl_id', '=', templateId],
    ]);
  }

  /// Components and by-products: `product.product` records.
  ///
  /// [excludeTemplateId] keeps the finished product out of the list — it
  /// cannot be consumed by its own bill of materials.
  Future<List<BomProductOption>> searchComponents(
    String query, {
    int? companyId,
    int? excludeTemplateId,
  }) {
    return _namedSearch('product.product', query, [
      // Odoo 18 added `combo` products, which are never made or consumed.
      ['type', '!=', 'combo'],
      ...companyDomain(companyId),
      if (excludeTemplateId != null)
        ['product_tmpl_id', '!=', excludeTemplateId],
    ]);
  }

  /// `name_search` plus the unit of measure of each result.
  ///
  /// Arguments are positional because Odoo 20 renamed `name_search`'s `args`
  /// to `domain`: `(name, domain, operator, limit)`.
  Future<List<BomProductOption>> _namedSearch(
    String model,
    String query,
    List<dynamic> domain, {
    bool isTemplate = false,
  }) async {
    final found = await _rpc(model, 'name_search', [
      query.trim(),
      domain,
      'ilike',
      pickerLimit,
    ]);
    final hits = _hits(found);
    if (hits.isEmpty) return const [];

    final details = await _rpc(model, 'read', [
      [for (final hit in hits) hit.id],
      isTemplate ? ['uom_id'] : ['uom_id', 'product_tmpl_id'],
    ]);
    final byId = <int, Map<String, dynamic>>{
      for (final row in odooRows(details))
        if (odooId(row['id']) case final int id) id: row,
    };

    // `name_search` order is kept: it is relevance order.
    return [
      for (final hit in hits)
        BomProductOption.fromJson({
          ...?byId[hit.id],
          'id': hit.id,
          'display_name': hit.name,
        }, isTemplate: isTemplate),
    ];
  }

  /// The `[id, name]` pairs of a `name_search` answer. Anything that is not a
  /// pair of an id and a name is skipped rather than cast.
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

  /// The company a new bill of materials belongs to unless told otherwise: the
  /// one selected in the app's company switcher.
  Future<int?> defaultCompanyId() => _activeCompany();

  /// The companies the user may put a bill of materials on.
  Future<List<BomChoice>> searchCompanies(String query) =>
      _choices('res.company', query, const []);

  /// The variant values a row of the bill of materials can be limited to: the
  /// values of the finished product's attributes that make variants (what Odoo
  /// offers in the *Apply on Variants* column).
  ///
  /// Each name reads `Attribute: Value`, as Odoo's own tags do.
  Future<List<BomChoice>> attributeValueChoices(int templateId) async {
    final rows = await _rpc(
      'product.template.attribute.value',
      'search_read',
      [
        [
          ['product_tmpl_id', '=', templateId],
          ['ptav_active', '=', true],
          ['attribute_line_id.attribute_id.create_variant', '!=', 'no_variant'],
        ],
      ],
      kwargs: {
        'fields': ['display_name'],
        'order': 'attribute_line_id, id',
        'limit': 200,
      },
    );
    return [
      for (final row in odooRows(rows))
        if (odooId(row['id']) case final id?)
          BomChoice(id, odooText(row['display_name'])),
    ];
  }

  /// Work centers for an operation.
  Future<List<BomChoice>> searchWorkcenters(String query, {int? companyId}) =>
      _choices('mrp.workcenter', query, companyDomain(companyId));

  /// Operation types of manufacturing (`code = mrp_operation`).
  Future<List<BomChoice>> searchOperationTypes(
    String query, {
    int? companyId,
  }) => _choices('stock.picking.type', query, [
    ['code', '=', 'mrp_operation'],
    ...companyDomain(companyId),
  ]);

  Future<List<BomChoice>> _choices(
    String model,
    String query,
    List<dynamic> domain,
  ) async {
    final found = await _rpc(model, 'name_search', [
      query.trim(),
      domain,
      'ilike',
      pickerLimit,
    ]);
    return _hits(found);
  }

  /// The units a product may be measured in on a bill of materials row — what
  /// Odoo's own *Unit* dropdown offers, in its order.
  ///
  /// Odoo 17 and 18 offer every unit of the product's category (the field's
  /// domain is `category_id = product_uom_category_id`).
  ///
  /// From 19 there are no categories and the field has no domain: every active
  /// unit is offered, the ones of the product's own family — the units under
  /// the same reference unit, whose `parent_path` (`root/child/…/`) starts with
  /// the same root — listed before the others. Each carries Odoo's muted
  /// "relative" text (`Pack of 6` → `6 Units`, `kg` → `1000 Units`): its size
  /// next to the product's own unit, which is what tells `g` from `kg`.
  ///
  /// [productId] is a `product.product`, or a `product.template` with
  /// [isTemplate] — the finished product of a bill of materials is a template.
  Future<List<BomChoice>> uomChoices(
    int productId, {
    bool isTemplate = false,
  }) async {
    final schema = await this.schema();

    final product = await _rpc(
      isTemplate ? 'product.template' : 'product.product',
      'read',
      [
        [productId],
        ['uom_id'],
      ],
    );
    final own = many2oneId(odooFirstRow(product)?['uom_id']);
    if (own == null) return const [];

    if (schema.uomHasCategory) {
      final units = await _rpc(
        'uom.uom',
        'search_read',
        [
          [
            [
              'category_id.uom_ids',
              'in',
              [own],
            ],
          ],
        ],
        kwargs: {
          'fields': ['id', 'name'],
        },
      );
      return [
        for (final unit in odooRows(units))
          if (odooId(unit['id']) case final int id)
            BomChoice(id, odooText(unit['name'])),
      ];
    }

    // The product's own unit is read on its own: it still reads when it has
    // been archived, which the search below would not return.
    final ownRow = odooFirstRow(
      await _rpc('uom.uom', 'read', [
        [own],
        ['name', 'parent_path', 'factor'],
      ]),
    );
    final ownName = odooText(ownRow?['name']);
    final ownFactor = odooNumber(ownRow?['factor']);
    final root = _familyRoot(odooText(ownRow?['parent_path']));
    final digits = await _unitDigits();

    final units = await _rpc(
      'uom.uom',
      'search_read',
      [<dynamic>[]],
      kwargs: {
        'fields': [
          'id',
          'name',
          'parent_path',
          'factor',
          'relative_factor',
          'relative_uom_id',
        ],
      },
    );

    final family = <BomChoice>[];
    final others = <BomChoice>[];
    for (final unit in odooRows(units)) {
      final id = odooId(unit['id']);
      if (id == null) continue;

      final sameFamily =
          root != null && _familyRoot(odooText(unit['parent_path'])) == root;
      final relativeUnit = many2oneName(unit['relative_uom_id']);

      // Odoo's `Many2XUomTagsAutocomplete`: the size against the product's own
      // unit, or — inside its family, where a unit is defined against another —
      // against that unit.
      var detail = '';
      if (id != own) {
        if (ownFactor > 0 && ownName.isNotEmpty) {
          detail =
              '${_roundedUnits(odooNumber(unit['factor']) / ownFactor, digits)}'
              ' $ownName';
        }
        if (sameFamily && relativeUnit.isNotEmpty) {
          detail =
              '${_roundedUnits(odooNumber(unit['relative_factor']), digits)}'
              ' $relativeUnit';
        }
      }

      (sameFamily ? family : others).add(
        BomChoice(id, odooText(unit['name']), detail: detail),
      );
    }
    return [...family, ...others];
  }

  /// The id at the start of a `parent_path` (`3/5/` → `3`), null when empty.
  static String? _familyRoot(String path) {
    final root = path.split('/').first;
    return int.tryParse(root) == null ? null : root;
  }

  /// A size rounded to the "Product Unit" precision and written without
  /// needless zeros: `6`, `0.02`, `3785.41`.
  static String _roundedUnits(double value, int digits) =>
      formatQuantity(double.parse(value.toStringAsFixed(digits)));

  /// How many decimals Odoo keeps for a unit's quantity (the "Product Unit"
  /// decimal precision, 2 unless configured otherwise).
  Future<int> _unitDigits() async {
    try {
      final digits = await _rpc('decimal.precision', 'precision_get', [
        'Product Unit',
      ]);
      if (digits is int && digits >= 0 && digits <= 8) return digits;
    } catch (_) {
      // The text only helps choosing; a missing precision must not hide units.
    }
    return 2;
  }

  // ───────────────────────────── writes ─────────────────────────────

  /// Creates the bill of materials and returns its id.
  Future<int> create(BomDraft draft) async {
    final schema = await this.schema();
    final id = await _rpc('mrp.bom', 'create', [
      BomPayload.create(draft, schema),
    ], write: true);
    final created = _idFrom(id);
    if (created != null) return created;
    throw const BomException(
      'The server did not confirm the bill of materials was created.',
    );
  }

  /// Saves what changed between [original] and [edited]; does nothing when
  /// nothing did.
  Future<void> update(int id, BomDetail original, BomDraft edited) async {
    final schema = await this.schema();
    final values = BomPayload.update(original, edited, schema);
    if (values.isEmpty) return;
    await _rpc('mrp.bom', 'write', [
      [id],
      values,
    ], write: true);
  }

  /// Archives the bill of materials (and its operations, as Odoo does).
  Future<void> archive(int id) => _rpc('mrp.bom', 'action_archive', [
    [id],
  ], write: true);

  Future<void> unarchive(int id) => _rpc('mrp.bom', 'action_unarchive', [
    [id],
  ], write: true);

  /// Deletes the bill of materials. Odoo refuses while manufacturing orders
  /// still use it, with a message that says so.
  Future<void> delete(int id) => _rpc('mrp.bom', 'unlink', [
    [id],
  ], write: true);

  /// Duplicates the bill of materials and returns the copy's id.
  Future<int> duplicate(int id) async {
    final copy = await _rpc('mrp.bom', 'copy', [
      [id],
    ], write: true);
    // A single id on 17-18, a list of ids where `copy` no longer declares what
    // it returns.
    final duplicate = _idFrom(copy);
    if (duplicate != null) return duplicate;
    throw const BomException(
      'The server did not confirm the bill of materials was duplicated.',
    );
  }
}
