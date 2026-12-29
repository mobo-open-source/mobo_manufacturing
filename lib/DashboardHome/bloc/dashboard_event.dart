import 'dart:async';

import 'package:equatable/equatable.dart';

import '../model/dashboard_models.dart';

/// Base class of the events of the dashboard.
abstract class DashboardEvent extends Equatable {
  const DashboardEvent();

  @override
  List<Object?> get props => [];
}

/// First load, when the dashboard is shown. Ignored once it has loaded.
class DashboardStarted extends DashboardEvent {
  const DashboardStarted();
}

/// Asks for every number again.
///
/// A pull to refresh shows each card as a loading block while it waits, and
/// keeps the old number only as what to fall back on if the answer does not
/// come. The refresh the dashboard makes by itself when it is shown again
/// ([silent]) leaves the numbers on screen instead: nobody asked for it, so it
/// must not flash.
class DashboardRefreshed extends DashboardEvent {
  /// Completed when the refresh is over, for the refresh indicator to wait on.
  final Completer<void>? done;

  /// Ask without putting the cards back to loading.
  final bool silent;

  const DashboardRefreshed({this.done, this.silent = false});

  @override
  List<Object?> get props => [done, silent];
}

/// The numbers belong to another company now (the user switched): drop them and
/// load again.
class DashboardReloaded extends DashboardEvent {
  const DashboardReloaded();
}

/// Asks for one number again — the retry of a card that failed.
class DashboardMetricRetried extends DashboardEvent {
  final DashboardMetric metric;

  const DashboardMetricRetried(this.metric);

  @override
  List<Object?> get props => [metric];
}

/// Asks for the work centers again.
class DashboardWorkCentersRetried extends DashboardEvent {
  const DashboardWorkCentersRetried();
}

/// Asks for the charts again.
class DashboardAnalyticsRetried extends DashboardEvent {
  const DashboardAnalyticsRetried();
}

/// The signed-in account changed: forget everything of the previous one.
class DashboardReset extends DashboardEvent {
  const DashboardReset();
}
