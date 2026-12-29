import 'package:equatable/equatable.dart';

import '../model/work_center_models.dart';

/// What the list is fetched with: the page, the search, the filters and the
/// grouping. Held by every state, so the header can keep showing them while a
/// page loads or after it failed.
class WorkCenterQuery extends Equatable {
  final int page;
  final String search;

  /// `normal`, `done`, `blocked`; empty means all of them.
  final List<String> states;
  final List<int> tagIds;

  /// Show only archived work centers (Odoo's *Archived* filter).
  final bool archivedOnly;

  /// `state` or `company`; null for no grouping.
  final String? groupBy;

  const WorkCenterQuery({
    this.page = 0,
    this.search = '',
    this.states = const [],
    this.tagIds = const [],
    this.archivedOnly = false,
    this.groupBy,
  });

  /// Whether a filter (not the search) narrows the list.
  bool get hasFilters => states.isNotEmpty || tagIds.isNotEmpty || archivedOnly;

  bool get isGrouped {
    final key = groupBy;
    return key != null && key.isNotEmpty;
  }

  /// The filters as the header counts them.
  List<String> get filterKeys => [
    ...states,
    for (final id in tagIds) 'tag:$id',
    if (archivedOnly) 'archived',
  ];

  WorkCenterQuery copyWith({int? page, String? search}) => WorkCenterQuery(
    page: page ?? this.page,
    search: search ?? this.search,
    states: states,
    tagIds: tagIds,
    archivedOnly: archivedOnly,
    groupBy: groupBy,
  );

  @override
  List<Object?> get props => [
    page,
    search,
    states,
    tagIds,
    archivedOnly,
    groupBy,
  ];
}

/// Base class of the states of the Work Centers list.
abstract class WorkCenterListState extends Equatable {
  final WorkCenterQuery query;

  const WorkCenterListState(this.query);

  @override
  List<Object?> get props => [query];
}

/// Nothing requested yet.
class WorkCenterListInitial extends WorkCenterListState {
  const WorkCenterListInitial() : super(const WorkCenterQuery());
}

/// A page is being fetched. [previous] is what was on screen before, so a
/// header can keep its counts while the page underneath is a placeholder.
class WorkCenterListLoading extends WorkCenterListState {
  final WorkCenterListLoaded? previous;

  const WorkCenterListLoading(super.query, {this.previous});

  @override
  List<Object?> get props => [query, previous];
}

/// One group of the grouped list.
class WorkCenterGroup extends Equatable {
  final String name;
  final List<WorkCenterItem> items;

  const WorkCenterGroup(this.name, this.items);

  @override
  List<Object?> get props => [name, items];
}

/// The label of a work center state, as the list groups and filters by it.
String workCenterStateLabel(WorkCenterState state) => switch (state) {
  WorkCenterState.idle => 'Idle',
  WorkCenterState.running => 'In Progress',
  WorkCenterState.blocked => 'Blocked',
};

/// A page of work centers.
class WorkCenterListLoaded extends WorkCenterListState {
  final List<WorkCenterItem> items;
  final int total;

  /// Group name → expanded. A group not in the map is expanded.
  final Map<String, bool> groupExpanded;

  /// Set when a background refresh failed: the list stays on screen and the
  /// page tells the user why it could not be updated.
  final String? refreshError;

  /// Counts the failed refreshes, so two failures with the same message are
  /// still two different states (and two notices) instead of one.
  final int refreshFailures;

  const WorkCenterListLoaded({
    required WorkCenterQuery query,
    required this.items,
    required this.total,
    this.groupExpanded = const {},
    this.refreshError,
    this.refreshFailures = 0,
  }) : super(query);

  /// The items under the group headers, in the order the server returned them
  /// (it sorts by the group, so each group is contiguous). Empty when not
  /// grouped.
  List<WorkCenterGroup> get groups {
    final key = query.groupBy;
    if (key == null || key.isEmpty) return const [];

    String nameOf(WorkCenterItem item) {
      final name = key == 'company'
          ? item.companyName
          : workCenterStateLabel(item.state);
      return name.isEmpty ? 'None' : name;
    }

    final byName = <String, List<WorkCenterItem>>{};
    for (final item in items) {
      byName.putIfAbsent(nameOf(item), () => []).add(item);
    }
    return [
      for (final entry in byName.entries)
        WorkCenterGroup(entry.key, entry.value),
    ];
  }

  WorkCenterListLoaded copyWith({
    Map<String, bool>? groupExpanded,
    String? refreshError,
    int? refreshFailures,
    bool clearRefreshError = false,
  }) => WorkCenterListLoaded(
    query: query,
    items: items,
    total: total,
    groupExpanded: groupExpanded ?? this.groupExpanded,
    refreshError: clearRefreshError
        ? null
        : (refreshError ?? this.refreshError),
    refreshFailures: refreshFailures ?? this.refreshFailures,
  );

  @override
  List<Object?> get props => [
    query,
    items,
    total,
    groupExpanded,
    refreshError,
    refreshFailures,
  ];
}

/// The page could not be fetched. [message] is readable text for the screen.
class WorkCenterListFailure extends WorkCenterListState {
  final String message;

  const WorkCenterListFailure(super.query, this.message);

  @override
  List<Object?> get props => [query, message];
}
