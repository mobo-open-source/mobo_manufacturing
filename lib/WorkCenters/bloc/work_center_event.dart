import 'dart:async';

import 'package:equatable/equatable.dart';

/// Base class of the events of the Work Centers list.
abstract class WorkCenterEvent extends Equatable {
  const WorkCenterEvent();

  @override
  List<Object?> get props => [];
}

/// First load of the list, from page 0 with no search or filter.
class WorkCentersStarted extends WorkCenterEvent {
  const WorkCentersStarted();
}

/// Moves to another page of the current search and filters.
class WorkCentersPageRequested extends WorkCenterEvent {
  final int page;

  const WorkCentersPageRequested(this.page);

  @override
  List<Object?> get props => [page];
}

/// The search text changed (already debounced by the page).
class WorkCentersSearchChanged extends WorkCenterEvent {
  final String search;

  const WorkCentersSearchChanged(this.search);

  @override
  List<Object?> get props => [search];
}

/// Applies the filter sheet: the filters and the grouping together, from page
/// 0, keeping the search.
class WorkCentersFiltersApplied extends WorkCenterEvent {
  /// `normal`, `done` or `blocked` — Odoo's `working_state` values.
  final List<String> states;
  final List<int> tagIds;
  final bool archivedOnly;

  /// `state` or `company`; null for no grouping.
  final String? groupBy;

  const WorkCentersFiltersApplied({
    this.states = const [],
    this.tagIds = const [],
    this.archivedOnly = false,
    this.groupBy,
  });

  @override
  List<Object?> get props => [states, tagIds, archivedOnly, groupBy];
}

/// Drops every filter and the grouping, keeping the search.
class WorkCentersFiltersCleared extends WorkCenterEvent {
  const WorkCentersFiltersCleared();
}

/// Fetches the current page again without clearing the list first — pull to
/// refresh, or a list that may have changed behind a detail screen.
///
/// [done] completes when the fetch has finished, so a `RefreshIndicator` knows
/// when to stop spinning: a refresh that returns identical rows emits an equal
/// state, which a bloc swallows, so the state stream cannot be waited on.
class WorkCentersRefreshed extends WorkCenterEvent {
  final Completer<void>? done;

  const WorkCentersRefreshed({this.done});

  @override
  List<Object?> get props => [done];
}

/// Fetches the current page again after a failure, showing the loading state.
class WorkCentersRetried extends WorkCenterEvent {
  const WorkCentersRetried();
}

/// Expands or collapses one group of the grouped list. No request.
class WorkCentersGroupToggled extends WorkCenterEvent {
  final String group;

  const WorkCentersGroupToggled(this.group);

  @override
  List<Object?> get props => [group];
}
