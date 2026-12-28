import 'package:equatable/equatable.dart';

import '../model/dashboard_models.dart';

/// Everything the dashboard shows.
///
/// One state for the whole screen, with each number carrying its own
/// loading / loaded / failed status — a card that failed is not a reason to
/// hide the others.
class DashboardState extends Equatable {
  final Map<DashboardMetric, MetricValue> metrics;
  final WorkCenterBoard workCenters;
  final AnalyticsBoard analytics;

  /// Whether the first load has been asked for.
  final bool started;

  /// A pull to refresh is running; the numbers on screen are the old ones.
  final bool refreshing;

  /// When the numbers were last asked for and every answer was in.
  final DateTime? updatedAt;

  const DashboardState({
    this.metrics = const {},
    this.workCenters = const WorkCenterBoard.loading(),
    this.analytics = const AnalyticsBoard.loading(),
    this.started = false,
    this.refreshing = false,
    this.updatedAt,
  });

  /// Where it stands before anything is asked for.
  const DashboardState.initial() : this();

  /// The answer for [metric]; still loading when nothing is known yet.
  MetricValue valueOf(DashboardMetric metric) =>
      metrics[metric] ?? const MetricValue.loading();

  /// The number of [metric], when it is known.
  int? countOf(DashboardMetric metric) => valueOf(metric).value;

  /// Every card failed and none has a number: the server (or the network) is
  /// the problem, not one request, and the screen says so once.
  bool get allFailed =>
      started &&
      DashboardMetric.values.every((metric) => valueOf(metric).isFailed) &&
      workCenters.isFailed;

  /// The message of the first failure — the one a full-screen error shows.
  String? get firstError {
    for (final metric in DashboardMetric.values) {
      final error = valueOf(metric).error;
      if (error != null) return error;
    }
    return workCenters.error;
  }

  /// Whether any card still waits for its first answer.
  bool get isLoading =>
      !started ||
      DashboardMetric.values.any((metric) => valueOf(metric).loading);

  DashboardState copyWith({
    Map<DashboardMetric, MetricValue>? metrics,
    WorkCenterBoard? workCenters,
    AnalyticsBoard? analytics,
    bool? started,
    bool? refreshing,
    DateTime? updatedAt,
  }) => DashboardState(
    metrics: metrics ?? this.metrics,
    workCenters: workCenters ?? this.workCenters,
    analytics: analytics ?? this.analytics,
    started: started ?? this.started,
    refreshing: refreshing ?? this.refreshing,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  /// This state with the answer for [metric] replaced.
  DashboardState withMetric(DashboardMetric metric, MetricValue value) =>
      copyWith(metrics: {...metrics, metric: value});

  @override
  List<Object?> get props => [
    metrics,
    workCenters,
    analytics,
    started,
    refreshing,
    updatedAt,
  ];
}
