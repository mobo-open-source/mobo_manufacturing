import 'dart:async';

import '../../BoM/model/bom_models.dart'
    show odooId, odooInt, odooNumber, odooRows, odooText;
import '../../MO/pages/MoForm/service/mo_production_service.dart' show OdooCall;
import '../../MO/services/mo_delay_support.dart';
import '../../MO/services/mo_filters.dart';
import '../../core/company/services/connectivity_service.dart';
import '../../core/company/session/company_session_manager.dart';
import '../model/dashboard_models.dart';

/// Every Odoo call of the dashboard.
///
/// A card's number is `search_count` of **the domain its list fetches with** —
/// the lists and the dashboard share those definitions (`mo_filters.dart`,
/// `work_order_filters.dart`),
/// so tapping a card always opens exactly as many rows as it said.
///
/// Counting rather than reading keeps the dashboard cheap: one small request
/// per card, none of them carrying a record. Each card is asked on its own, so
/// one slow or refused request never blanks the others.
///
/// The work center overview is read the way Odoo's own overview reads it: the
/// counts and the OEE are fields of `mrp.workcenter`, so the numbers are Odoo's.
/// Where Odoo 17 to 20 differ (the weekly load graph is not on 17), the server
/// is asked what it has instead of the version being compared.
class DashboardService {
  static const Duration defaultTimeout = Duration(seconds: 30);

  /// Work centers shown: a bound, not a page — a shop floor has a handful.
  static const int workCenterLimit = 50;

  final OdooCall _call;
  final Future<void> Function() _ensureOnline;
  final DateTime Function() _now;
  final Duration _timeout;

  Future<bool>? _graphField;

  /// The [CompanySessionManager.identityGeneration] [_graphField] was asked
  /// for: the next account may be on a server of another version.
  int _graphGeneration = -1;

  DashboardService({
    OdooCall? call,
    Future<void> Function()? ensureOnline,
    DateTime Function()? now,
    Duration? timeout,
  }) : _call =
           call ??
           ((payload) => CompanySessionManager.callKwWithCompany(payload)),
       _ensureOnline = ensureOnline ?? _requireNetwork,
       _now = now ?? DateTime.now,
       _timeout = timeout ?? defaultTimeout;

  final MoDelaySupport _delaySupport = MoDelaySupport();

  /// Forgets what was learned about the server — called when the account
  /// changes, since the next one may live on a server of another version.
  void resetCache() {
    _graphField = null;
    _delaySupport.reset();
  }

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

  /// One guarded call: offline fails at once, a stalled one gives up.
  Future<dynamic> _rpc(
    String model,
    String method,
    List<dynamic> args, {
    Map<String, dynamic> kwargs = const {},
  }) async {
    await _ensureOnline();
    return _call({
      'model': model,
      'method': method,
      'args': args,
      'kwargs': kwargs,
    }).timeout(_timeout);
  }

  /// Whether the server has the weekly load graph of the work center overview
  /// (`kanban_dashboard_graph`, from Odoo 18).
  ///
  /// Remembered, and forgotten again on failure so the next refresh retries
  /// instead of caching a guess.
  Future<bool> _hasGraphField() {
    final generation = CompanySessionManager.identityGeneration;
    final known = _graphField;
    if (known != null && _graphGeneration == generation) return known;

    final probe = () async {
      final response = await _rpc('mrp.workcenter', 'fields_get', [
        ['kanban_dashboard_graph'],
        ['type'],
      ]);
      return response is Map && response.containsKey('kanban_dashboard_graph');
    }();
    _graphField = probe;
    _graphGeneration = generation;
    probe.catchError((_) {
      if (identical(_graphField, probe)) _graphField = null;
      return false;
    });
    return probe;
  }

  // ─────────────────────────────── counts ───────────────────────────────

  /// The model and domain [metric] counts.
  Future<(String, List<dynamic>)> queryFor(DashboardMetric metric) async {
    final link = metric.link;
    final filters = link.filters;

    switch (link.tab) {
      case DashboardTab.manufacturingOrders:
        return (
          'mrp.production',
          [
            ...manufacturingOrderBaseDomain,
            ...manufacturingOrderFilterDomain(
              filters,
              now: _now(),
              hasIsDelayed:
                  filters.contains('delays') &&
                  await _delaySupport.hasIsDelayed(
                    (payload) => _call(payload).timeout(_timeout),
                  ),
            ),
          ],
        );

      case DashboardTab.workOrders:
        // The work orders are not counted: the work center overview carries
        // Odoo's own counts per work center.
        throw ArgumentError('${metric.name} is not a counted card');
    }
  }

  /// How many records [metric] stands for.
  Future<int> count(DashboardMetric metric) async {
    final (model, domain) = await queryFor(metric);
    final total = await _rpc(model, 'search_count', [domain]);
    if (total is int) return total;
    if (total is num) return total.toInt();
    throw StateError('$model.search_count answered with $total');
  }

  // ──────────────────────────── work centers ────────────────────────────

  /// The fields of a work center card of Odoo's overview.
  static const List<String> _workCenterFields = [
    'name',
    'working_state',
    'workorder_count',
    'workorder_ready_count',
    'workorder_progress_count',
    'workorder_late_count',
    'oee',
    'oee_target',
  ];

  /// The work centers with what their cards show in Odoo's overview: status,
  /// work orders to do, to launch, in progress and late, OEE against its
  /// target, and the weekly load.
  Future<List<WorkCenterOverview>> workCenters() async {
    final hasGraph = await _hasGraphField();

    final response = await _rpc(
      'mrp.workcenter',
      'search_read',
      [<dynamic>[]],
      kwargs: {
        'fields': [
          ..._workCenterFields,
          if (hasGraph) 'kanban_dashboard_graph',
        ],
        'order': 'sequence, id',
        'limit': workCenterLimit,
      },
    );

    return [
      for (final row in odooRows(response))
        if (odooId(row['id']) case final id?)
          WorkCenterOverview(
            id: id,
            name: odooText(row['name']).isEmpty
                ? 'Work center $id'
                : odooText(row['name']),
            state: WorkCenterState.fromOdoo(row['working_state']),
            total: odooInt(row['workorder_count']),
            ready: odooInt(row['workorder_ready_count']),
            inProgress: odooInt(row['workorder_progress_count']),
            late: odooInt(row['workorder_late_count']),
            oee: odooNumber(row['oee']),
            oeeTarget: odooNumber(row['oee_target']),
            graph: WorkCenterLoadGraph.parse(row['kanban_dashboard_graph']),
          ),
    ];
  }

  // ───────────────────────────── analytics ─────────────────────────────

  /// Orders read for the charts: a bound, not a page — a month of a busy shop
  /// floor fits well under it.
  static const int analyticsLimit = 5000;

  /// The charts: the manufacturing orders finished over the last
  /// [ProductionAnalytics.topProductDays] days, read in one request and drawn
  /// as the quantity produced each day and the products produced the most.
  ///
  /// The days are the user's own: the window starts at local midnight and is
  /// sent to Odoo as the UTC time it is.
  Future<ProductionAnalytics> analytics() async {
    final now = _now();
    final since = DateTime(
      now.year,
      now.month,
      now.day - (ProductionAnalytics.topProductDays - 1),
    );

    final response = await _rpc(
      'mrp.production',
      'search_read',
      [
        [
          ['state', '=', 'done'],
          ['date_finished', '>=', _odooDateTime(since)],
        ],
      ],
      kwargs: {
        'fields': ['product_id', 'qty_produced', 'date_finished'],
        'order': 'date_finished desc',
        'limit': analyticsLimit,
      },
    );

    return ProductionAnalytics.fromRows(odooRows(response), now: now);
  }

  /// [local] as Odoo stores a datetime: UTC, `yyyy-MM-dd HH:mm:ss`.
  static String _odooDateTime(DateTime local) {
    final utc = local.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}-${two(utc.month)}-'
        '${two(utc.day)} ${two(utc.hour)}:${two(utc.minute)}:'
        '${two(utc.second)}';
  }
}
