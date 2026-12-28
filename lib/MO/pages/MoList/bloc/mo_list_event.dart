import 'package:equatable/equatable.dart';

/// Base class for all events in the Manufacturing Orders (MO) list feature.
/// All events must extend this class to ensure proper equality comparison.
abstract class MOListEvent extends Equatable {
  const MOListEvent();

  @override
  List<Object?> get props => [];
}

/// Primary event to fetch or refresh the list of Manufacturing Orders.
///
/// The bloc owns the query — search, filters, grouping, date unit — so this
/// only says which page to load and, optionally, a new search. Whatever it
/// leaves out is kept: a reload, a page turn or a pull to refresh never loses
/// what the list is narrowed by.
class FetchMOList extends MOListEvent {
  final int page;
  final int itemsPerPage;

  /// The new search; null keeps the current one, empty ends it.
  final String? searchTerm;
  final String? userTz;
  final String selectedView;

  const FetchMOList({
    this.page = 0,
    this.itemsPerPage = 40,
    this.searchTerm,
    this.userTz,
    this.selectedView = "list",
  });

  @override
  List<Object?> get props => [page, itemsPerPage, searchTerm, userTz];
}

/// Event triggered when user wants to reset all filters and grouping settings.
///
/// Usually fired from "Clear All" button in filter bottom sheet.
/// Resets state and triggers fresh fetch from page 0.
class ClearFilters extends MOListEvent {
  const ClearFilters();
}

/// Puts the list back as it is when first opened: the default filter (*To Do*)
/// and no search or grouping, then reloads from page 0.
///
/// For a screen that borrowed the list and hands it back — unlike
/// [ClearFilters], which is the user asking to see everything.
class RestoreDefaultFilters extends MOListEvent {
  const RestoreDefaultFilters();
}

/// Shows the list in another order — an `order` of [manufacturingOrderSorts];
/// empty is Odoo's own — from its first page.
class SortMOList extends MOListEvent {
  final String order;
  const SortMOList(this.order);

  @override
  List<Object?> get props => [order];
}

/// Event fired when user applies new filter selection and/or grouping from
/// the filter & group-by bottom sheet.
///
/// Carries the new filter list and grouping choice to be persisted
/// and used in subsequent data fetches.
class ApplyFiltersAndGroupBy extends MOListEvent {
  final List<String> filters;
  final String? groupBy;
  final String? startDateUnit;

  const ApplyFiltersAndGroupBy({
    required this.filters,
    this.groupBy,
    this.startDateUnit,
  });
}

/// Event dispatched when user taps to expand or collapse a specific group
/// in the grouped list view (e.g. all MOs for "Product X" or "In Progress").
///
/// Only updates UI expansion state — does not trigger data reload.
class ToggleGroupExpanded extends MOListEvent {
  final String groupName;
  const ToggleGroupExpanded(this.groupName);
}

/// Event that drops every loaded Manufacturing Order and returns the bloc to
/// its initial state.
///
/// This bloc is provided above the navigator, so it survives the
/// `pushAndRemoveUntil` that follows an account switch or a logout. Without an
/// explicit reset it keeps rendering the previous user's orders until — and
/// only if — the next fetch succeeds.
class ResetMOList extends MOListEvent {
  const ResetMOList();
}
