import 'dart:async';

import 'package:equatable/equatable.dart';

/// Base class of the events of the Bill of Materials list.
abstract class BomEvent extends Equatable {
  const BomEvent();

  @override
  List<Object?> get props => [];
}

/// First load of the list, from page 0 with no search or filter.
class BomStarted extends BomEvent {
  const BomStarted();
}

/// Moves to another page of the current search and filters.
class BomPageRequested extends BomEvent {
  final int page;

  const BomPageRequested(this.page);

  @override
  List<Object?> get props => [page];
}

/// The search box changed. Goes back to page 0.
class BomSearchChanged extends BomEvent {
  final String search;

  const BomSearchChanged(this.search);

  @override
  List<Object?> get props => [search];
}

/// New filters and grouping from the filter sheet. Goes back to page 0.
class BomFiltersApplied extends BomEvent {
  final List<String> types;
  final bool archivedOnly;
  final String? groupBy;

  const BomFiltersApplied({
    this.types = const [],
    this.archivedOnly = false,
    this.groupBy,
  });

  @override
  List<Object?> get props => [types, archivedOnly, groupBy];
}

/// Drops every filter and the grouping, keeping the search.
class BomFiltersCleared extends BomEvent {
  const BomFiltersCleared();
}

/// Fetches the current page again without clearing the list first — pull to
/// refresh, or a list that may have changed behind a detail screen.
///
/// [done] completes when the fetch has finished, so a `RefreshIndicator` knows
/// when to stop spinning: a refresh that returns identical rows emits an equal
/// state, which a bloc swallows, so the state stream cannot be waited on.
class BomRefreshed extends BomEvent {
  final Completer<void>? done;

  const BomRefreshed({this.done});

  @override
  List<Object?> get props => [done];
}

/// Fetches the current page again after a failure, showing the loading state.
class BomRetried extends BomEvent {
  const BomRetried();
}

/// The company (or the data behind it) changed: fetch from page 0 again, but
/// only if the list was ever loaded — otherwise whoever opens it first loads
/// it, and a tab nobody visited costs no request.
class BomReloaded extends BomEvent {
  const BomReloaded();
}

/// Expands or collapses one group of the grouped list. No request.
class BomGroupToggled extends BomEvent {
  final String group;

  const BomGroupToggled(this.group);

  @override
  List<Object?> get props => [group];
}

/// Drops everything loaded and returns to the initial state.
///
/// The bloc lives above the navigator and survives an account switch, so the
/// outgoing user's bills of materials have to be cleared explicitly.
class BomReset extends BomEvent {
  const BomReset();
}
