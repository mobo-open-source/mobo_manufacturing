import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../BoM/model/bom_models.dart'
    show many2oneId, many2oneName, odooNumber, odooText;

/// The list a dashboard card opens.
enum DashboardTab { manufacturingOrders, workOrders }

/// Where a card leads: a list, with the filters that list shows for the very
/// rows the card counts.
class DashboardLink extends Equatable {
  final DashboardTab tab;

  /// The filter keys of that list's own filter sheet.
  final List<String> filters;

  /// For the work order list: only the work orders of this work center.
  final int? workCenterId;

  const DashboardLink(this.tab, {this.filters = const [], this.workCenterId});

  @override
  List<Object?> get props => [tab, filters, workCenterId];
}

/// A titled group of cards on the dashboard.
enum DashboardSection {
  manufacturingOrders('Manufacturing Orders');

  final String title;

  const DashboardSection(this.title);
}

/// One number on the dashboard: what it counts, how it is shown, and where
/// tapping it goes.
///
/// The [link] is the same filter the destination list offers, so the number on
/// a card is the number of rows that tap opens.
enum DashboardMetric {
  // Manufacturing orders.
  openOrders(
    DashboardSection.manufacturingOrders,
    'Open Orders',
    'Draft, confirmed\nand in progress',
    HugeIcons.strokeRoundedFactory02,
    Colors.green,
    // Odoo's Open Orders: draft, confirmed or in progress. Not the *To Do*
    // filter, which holds the orders to close as well, so the card said more
    // than its own words and than the cards below it add up to.
    DashboardLink(
      DashboardTab.manufacturingOrders,
      filters: ['draft', 'confirm', 'progress'],
    ),
  ),
  delayedOrders(
    DashboardSection.manufacturingOrders,
    'Delayed Orders',
    'Past their deadline\nor flagged late',
    HugeIcons.strokeRoundedAlert02,
    Colors.red,
    DashboardLink(DashboardTab.manufacturingOrders, filters: ['delays']),
  ),
  draftOrders(
    DashboardSection.manufacturingOrders,
    'Draft',
    'Not confirmed yet',
    HugeIcons.strokeRoundedFileEdit,
    Colors.blue,
    DashboardLink(DashboardTab.manufacturingOrders, filters: ['draft']),
  ),
  confirmedOrders(
    DashboardSection.manufacturingOrders,
    'Confirmed',
    'Ready to be started',
    HugeIcons.strokeRoundedTaskDone01,
    Colors.teal,
    DashboardLink(DashboardTab.manufacturingOrders, filters: ['confirm']),
  ),
  inProgressOrders(
    DashboardSection.manufacturingOrders,
    'In Progress',
    'Being produced\nright now',
    HugeIcons.strokeRoundedPlayCircle,
    Colors.orange,
    DashboardLink(DashboardTab.manufacturingOrders, filters: ['progress']),
  ),
  toCloseOrders(
    DashboardSection.manufacturingOrders,
    'To Close',
    'Produced, waiting\nto be closed',
    HugeIcons.strokeRoundedCheckmarkCircle01,
    Colors.green,
    DashboardLink(DashboardTab.manufacturingOrders, filters: ['close']),
  );

  final DashboardSection section;
  final String title;

  /// What the number means, in a few words; `\n` is where it may break.
  final String hint;
  final IconData icon;
  final Color color;
  final DashboardLink link;

  const DashboardMetric(
    this.section,
    this.title,
    this.hint,
    this.icon,
    this.color,
    this.link,
  );

  /// The cards of a section, in the order they are drawn.
  static List<DashboardMetric> of(DashboardSection section) => [
    for (final metric in values)
      if (metric.section == section) metric,
  ];
}

/// How one number stands: still loading, loaded, or failed.
///
/// A failure that happens while a number is already on screen (a refresh with
/// no signal) keeps that number and sets [error], so the card shows what it
/// last knew, marked as stale, instead of going blank.
class MetricValue extends Equatable {
  final int? value;
  final bool loading;

  /// Why it could not be fetched, in words; null when it could.
  final String? error;

  const MetricValue({this.value, this.loading = false, this.error});

  const MetricValue.loading() : this(loading: true);

  const MetricValue.loaded(int value) : this(value: value);

  const MetricValue.failed(String message, {int? previous})
    : this(value: previous, error: message);

  bool get hasValue => value != null;

  /// Failed, with nothing to show in its place.
  bool get isFailed => error != null && value == null;

  /// Showing an older number because the latest could not be fetched.
  bool get isStale => error != null && value != null;

  @override
  List<Object?> get props => [value, loading, error];
}

/// What a work center is doing now: Odoo's `working_state`.
enum WorkCenterState {
  /// `normal` — no work order in progress. Grey in Odoo.
  idle('No work order is in progress'),

  /// `done` (labelled "In Progress") — work orders are running. Green.
  running('Work orders are in progress'),

  /// `blocked` — the work center was blocked, for a reason. Red.
  blocked('Blocked');

  final String description;

  const WorkCenterState(this.description);

  static WorkCenterState fromOdoo(dynamic value) => switch (value) {
    'blocked' => blocked,
    'done' => running,
    _ => idle,
  };
}

/// The weekly load of a work center, as the bar graph of Odoo's work center
/// overview draws it: for each of the weeks shown, the hours planned up to the
/// work center's capacity, and the hours beyond it.
class WorkCenterLoadGraph extends Equatable {
  final List<String> labels;

  /// Hours planned in each week, up to [limit].
  final List<double> load;

  /// Hours planned in each week beyond [limit].
  final List<double> excess;

  /// The hours a week holds: the work center's calendar.
  final double limit;

  const WorkCenterLoadGraph({
    required this.labels,
    required this.load,
    required this.excess,
    required this.limit,
  });

  /// The busiest week, load and excess together.
  double get peak {
    var most = 0.0;
    for (var i = 0; i < load.length; i++) {
      final week = load[i] + excess[i];
      if (week > most) most = week;
    }
    return most;
  }

  /// Reads Odoo's `kanban_dashboard_graph`, a JSON text of
  /// `[{is_sample_data, labels, values: [load, limit, excess]}]`.
  ///
  /// Null when it is missing, cannot be read, does not line up, or is the
  /// sample drawing Odoo shows while there is no work order at all — a graph of
  /// made-up weeks would only mislead.
  static WorkCenterLoadGraph? parse(dynamic raw) {
    if (raw is! String || raw.isEmpty) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! List || decoded.isEmpty) return null;
    final first = decoded.first;
    if (first is! Map || first['is_sample_data'] == true) return null;

    final labels = first['labels'];
    final values = first['values'];
    if (labels is! List || values is! List || values.length < 3) return null;
    final load = values[0];
    final limit = values[1];
    final excess = values[2];
    if (load is! List || excess is! List || limit is! num) return null;
    if (labels.isEmpty ||
        load.length != labels.length ||
        excess.length != labels.length) {
      return null;
    }
    if (load.any((v) => v is! num) || excess.any((v) => v is! num)) return null;

    return WorkCenterLoadGraph(
      labels: [for (final label in labels) label.toString()],
      load: [
        for (final v in load)
          if (v is num) v.toDouble(),
      ],
      excess: [
        for (final v in excess)
          if (v is num) v.toDouble(),
      ],
      limit: limit.toDouble(),
    );
  }

  @override
  List<Object?> get props => [labels, load, excess, limit];
}

/// One work center, as a card of Odoo's work center overview shows it.
class WorkCenterOverview extends Equatable {
  final int id;
  final String name;
  final WorkCenterState state;

  /// Work orders still to do there (`workorder_count`).
  final int total;

  /// "To Launch" (`workorder_ready_count`).
  final int ready;

  /// `workorder_progress_count`.
  final int inProgress;

  /// `workorder_late_count`.
  final int late;

  /// Overall equipment effectiveness over the last month, in percent, and the
  /// target it is held against.
  final double oee;
  final double oeeTarget;

  /// The weekly load, when the server has it and there is something to draw.
  final WorkCenterLoadGraph? graph;

  const WorkCenterOverview({
    required this.id,
    required this.name,
    this.state = WorkCenterState.idle,
    this.total = 0,
    this.ready = 0,
    this.inProgress = 0,
    this.late = 0,
    this.oee = 0,
    this.oeeTarget = 0,
    this.graph,
  });

  /// Odoo shows the OEE in red when it falls short of its target.
  bool get belowTarget => oeeTarget > 0 && oee < oeeTarget;

  @override
  List<Object?> get props => [
    id,
    name,
    state,
    total,
    ready,
    inProgress,
    late,
    oee,
    oeeTarget,
    graph,
  ];
}

/// The work center overview of the dashboard: loading, loaded, or failed on its
/// own, so a refusal of this one request never hides the numbers.
class WorkCenterBoard extends Equatable {
  final List<WorkCenterOverview>? centers;
  final bool loading;
  final String? error;

  const WorkCenterBoard({this.centers, this.loading = false, this.error});

  const WorkCenterBoard.loading() : this(loading: true);

  bool get hasCenters => centers != null;

  /// Nothing to show, and not because there are none: it failed.
  bool get isFailed => error != null && centers == null;

  @override
  List<Object?> get props => [centers, loading, error];
}

/// What was produced on one day: the quantity of the orders finished that day,
/// and how many orders it took.
class DailyProduction extends Equatable {
  final DateTime day;
  final double quantity;
  final int orders;

  const DailyProduction({
    required this.day,
    this.quantity = 0,
    this.orders = 0,
  });

  @override
  List<Object?> get props => [day, quantity, orders];
}

/// What was produced of one product over the period.
class ProductProduction extends Equatable {
  final int id;
  final String name;
  final double quantity;
  final int orders;

  const ProductProduction({
    required this.id,
    required this.name,
    this.quantity = 0,
    this.orders = 0,
  });

  @override
  List<Object?> get props => [id, name, quantity, orders];
}

/// The charts of the dashboard, drawn from the manufacturing orders finished
/// lately: the quantity produced each day of the last week, and the products
/// that were produced the most over the last month.
class ProductionAnalytics extends Equatable {
  /// Days the trend covers, today included.
  static const int trendDays = 7;

  /// Days the top products cover, today included.
  static const int topProductDays = 30;

  /// Products drawn in the bar chart.
  static const int topProductCount = 6;

  /// One entry for each of the last [trendDays] days, oldest first — a day with
  /// nothing produced is there too, at zero.
  final List<DailyProduction> trend;

  /// The most produced products first.
  final List<ProductProduction> topProducts;

  const ProductionAnalytics({
    this.trend = const [],
    this.topProducts = const [],
  });

  /// Nothing was produced in the whole period: there is nothing to draw.
  bool get isEmpty =>
      topProducts.isEmpty && trend.every((day) => day.quantity == 0);

  /// Reads the manufacturing orders finished since [since] (`search_read` rows
  /// of `product_id`, `qty_produced` and `date_finished`).
  ///
  /// Odoo stores `date_finished` in UTC; a day is the user's own, so each time is
  /// turned to local time before it is given a day. A row that has no product,
  /// or no readable time, is left out rather than guessed at.
  factory ProductionAnalytics.fromRows(
    List<Map<String, dynamic>> rows, {
    required DateTime now,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final firstTrendDay = DateTime(
      today.year,
      today.month,
      today.day - (trendDays - 1),
    );

    final quantityOf = <DateTime, double>{};
    final ordersOf = <DateTime, int>{};
    final products = <int, ProductProduction>{};

    for (final row in rows) {
      final finished = parseOdooDateTime(row['date_finished']);
      final productId = many2oneId(row['product_id']);
      if (finished == null || productId == null) continue;

      final quantity = odooNumber(row['qty_produced']);
      final day = DateTime(finished.year, finished.month, finished.day);

      if (!day.isBefore(firstTrendDay) && !day.isAfter(today)) {
        quantityOf[day] = (quantityOf[day] ?? 0) + quantity;
        ordersOf[day] = (ordersOf[day] ?? 0) + 1;
      }

      final known = products[productId];
      final name = many2oneName(row['product_id']);
      products[productId] = ProductProduction(
        id: productId,
        name: known?.name ?? (name.isEmpty ? 'Product $productId' : name),
        quantity: (known?.quantity ?? 0) + quantity,
        orders: (known?.orders ?? 0) + 1,
      );
    }

    final top =
        products.values.where((product) => product.quantity > 0).toList()
          ..sort((a, b) => b.quantity.compareTo(a.quantity));

    return ProductionAnalytics(
      trend: [
        for (var i = 0; i < trendDays; i++)
          DailyProduction(
            day: DateTime(
              firstTrendDay.year,
              firstTrendDay.month,
              firstTrendDay.day + i,
            ),
            quantity:
                quantityOf[DateTime(
                  firstTrendDay.year,
                  firstTrendDay.month,
                  firstTrendDay.day + i,
                )] ??
                0,
            orders:
                ordersOf[DateTime(
                  firstTrendDay.year,
                  firstTrendDay.month,
                  firstTrendDay.day + i,
                )] ??
                0,
          ),
      ],
      topProducts: top.take(topProductCount).toList(),
    );
  }

  @override
  List<Object?> get props => [trend, topProducts];
}

/// An Odoo datetime (`2026-10-15 08:30:00`, UTC) in the device's time zone, or
/// null when it is unset (`false`) or not a datetime.
DateTime? parseOdooDateTime(dynamic value) {
  final text = odooText(value);
  if (text.isEmpty) return null;
  return DateTime.tryParse('${text.replaceFirst(' ', 'T')}Z')?.toLocal();
}

/// The charts of the dashboard: loading, loaded, or failed on their own, so a
/// refusal of this one request never hides the numbers or the work centers.
class AnalyticsBoard extends Equatable {
  final ProductionAnalytics? analytics;
  final bool loading;
  final String? error;

  const AnalyticsBoard({this.analytics, this.loading = false, this.error});

  const AnalyticsBoard.loading() : this(loading: true);

  bool get hasAnalytics => analytics != null;

  /// Nothing to show, and not because there is nothing: it failed.
  bool get isFailed => error != null && analytics == null;

  @override
  List<Object?> get props => [analytics, loading, error];
}
