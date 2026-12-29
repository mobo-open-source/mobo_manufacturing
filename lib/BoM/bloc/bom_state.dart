import 'package:equatable/equatable.dart';

import '../model/bom_models.dart';

/// What the list is fetched with: the page, the search, the filters and the
/// grouping. Held by every state, so the header can keep showing them while a
/// page loads or after it failed.
class BomQuery extends Equatable {
  final int page;
  final String search;

  /// BoM types to show, as alternatives; empty means all of them.
  final List<String> types;

  /// Show only archived bills of materials (Odoo's *Archived* filter).
  final bool archivedOnly;

  /// `product`, `type` or `uom`; null for no grouping.
  final String? groupBy;

  const BomQuery({
    this.page = 0,
    this.search = '',
    this.types = const [],
    this.archivedOnly = false,
    this.groupBy,
  });

  /// Whether a filter (not the search) narrows the list.
  bool get hasFilters => types.isNotEmpty || archivedOnly;

  bool get isGrouped {
    final key = groupBy;
    return key != null && key.isNotEmpty;
  }

  /// The filters as the header shows them: the types, then `archived`.
  List<String> get filterKeys => [...types, if (archivedOnly) 'archived'];

  BomQuery copyWith({
    int? page,
    String? search,
    List<String>? types,
    bool? archivedOnly,
    String? groupBy,
    bool clearGroupBy = false,
  }) {
    return BomQuery(
      page: page ?? this.page,
      search: search ?? this.search,
      types: types ?? this.types,
      archivedOnly: archivedOnly ?? this.archivedOnly,
      groupBy: clearGroupBy ? null : (groupBy ?? this.groupBy),
    );
  }

  @override
  List<Object?> get props => [page, search, types, archivedOnly, groupBy];
}

/// Base class of the states of the Bill of Materials list.
abstract class BomState extends Equatable {
  final BomQuery query;

  const BomState(this.query);

  @override
  List<Object?> get props => [query];
}

/// Nothing requested yet — or everything dropped by an account switch.
class BomInitial extends BomState {
  const BomInitial() : super(const BomQuery());
}

/// A page is being fetched. [previous] is what was on screen before, so a
/// header can keep its counts while the page underneath is a skeleton.
class BomLoading extends BomState {
  final BomLoaded? previous;

  const BomLoading(super.query, {this.previous});

  @override
  List<Object?> get props => [query, previous];
}

/// One group of the grouped list.
class BomGroup extends Equatable {
  final String name;
  final List<BomItem> items;

  const BomGroup(this.name, this.items);

  @override
  List<Object?> get props => [name, items];
}

/// A page of bills of materials.
class BomLoaded extends BomState {
  final List<BomItem> items;
  final int total;

  /// Group name → expanded. A group not in the map is expanded.
  final Map<String, bool> groupExpanded;

  /// Set when a background refresh failed: the list stays on screen and the
  /// page tells the user why it could not be updated.
  final String? refreshError;

  /// Counts the failed refreshes, so two failures with the same message are
  /// still two different states (and two notices) instead of one.
  final int refreshFailures;

  const BomLoaded({
    required BomQuery query,
    required this.items,
    required this.total,
    this.groupExpanded = const {},
    this.refreshError,
    this.refreshFailures = 0,
  }) : super(query);

  /// The items under the group headers, in the order the server returned them
  /// (it sorts by the group, so each group is contiguous). Empty when not
  /// grouped.
  List<BomGroup> get groups {
    final key = query.groupBy;
    if (key == null || key.isEmpty) return const [];

    String nameOf(BomItem item) {
      String name;
      switch (key) {
        case 'type':
          name = bomTypeLabel(item.type);
          break;
        case 'uom':
          name = item.uomName;
          break;
        default:
          name = item.productName;
      }
      return name.isEmpty ? 'None' : name;
    }

    // Told apart as the server tells them apart, so the groups shown are the
    // groups counted: two products called alike are two groups.
    Object keyOf(BomItem item) {
      switch (key) {
        case 'type':
          return item.type;
        case 'uom':
          return item.uomName;
        default:
          return item.productTemplateId ?? nameOf(item);
      }
    }

    final byKey = <Object, List<BomItem>>{};
    for (final item in items) {
      byKey.putIfAbsent(keyOf(item), () => []).add(item);
    }
    return [
      for (final group in byKey.values) BomGroup(nameOf(group.first), group),
    ];
  }

  BomLoaded copyWith({
    Map<String, bool>? groupExpanded,
    String? refreshError,
    int? refreshFailures,
    bool clearRefreshError = false,
  }) {
    return BomLoaded(
      query: query,
      items: items,
      total: total,
      groupExpanded: groupExpanded ?? this.groupExpanded,
      refreshError: clearRefreshError
          ? null
          : (refreshError ?? this.refreshError),
      refreshFailures: refreshFailures ?? this.refreshFailures,
    );
  }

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
class BomFailure extends BomState {
  final String message;

  const BomFailure(super.query, this.message);

  @override
  List<Object?> get props => [query, message];
}
