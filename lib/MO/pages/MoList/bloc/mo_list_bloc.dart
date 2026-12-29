import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/company/session/company_session_manager.dart';
import '../../../services/manufacturing_order_service.dart';
import '../../../services/mo_filters.dart';
import 'mo_list_event.dart';
import 'mo_list_state.dart';

/// Central BLoC managing the Manufacturing Orders list screen.
/// Handles data fetching, pagination, filtering, grouping, and UI interactions
/// like expanding/collapsing grouped sections.
class MOListBloc extends Bloc<MOListEvent, MOListState> {
  final ManufacturingOrderService _service;

  /// What the list is narrowed by. Held here, not read back off the state: the
  /// state is [MOListLoading] for most of the time while typing or paging, and
  /// anything read off it then would silently be dropped.
  String _searchTerm = '';

  /// Starts on the default (*To Do*), as Odoo opens the list. The bloc outlives
  /// the page, so a choice made later — including none at all — stays through
  /// tab switches and is only undone by an account change.
  List<String> _filters = manufacturingOrderDefaultFilters;
  String? _groupBy;
  String? _startDateUnit;

  /// The order the list is shown in, as sent to Odoo; empty is Odoo's own.
  String _order = '';

  /// The order the list is shown in (see [manufacturingOrderSorts]).
  String get order => _order;

  /// Counts the requests; an answer is only used if it is for the latest, so a
  /// slow answer for "ab" cannot replace the answer for "abc".
  int _latest = 0;

  /// The search the list was last fetched with.
  ///
  /// The page that owns the search box is disposed on every tab switch while
  /// this bloc lives on, so a page opening fresh reads this to learn that the
  /// list is still filtered by a search its empty box doesn't show — and clears
  /// it. Held here rather than on [MOListLoaded] because the state is
  /// [MOListLoading] for most of the time while typing.
  String get searchTerm => _searchTerm;

  MOListBloc(this._service) : super(MOListInitial()) {
    on<FetchMOList>(_onFetchMOList);
    on<ClearFilters>(_onClearFilters);
    on<RestoreDefaultFilters>(_onRestoreDefaultFilters);
    on<SortMOList>((event, emit) {
      _order = event.order;
      return _load(emit, const FetchMOList(page: 0));
    });
    on<ApplyFiltersAndGroupBy>(_onApplyFiltersAndGroupBy);
    on<ToggleGroupExpanded>(_onToggleGroupExpanded);
    on<ResetMOList>(_onReset);
  }

  /// Clears all loaded orders so nothing from the previous account can be shown.
  void _onReset(ResetMOList event, Emitter<MOListState> emit) {
    _latest++;
    _searchTerm = '';
    _filters = manufacturingOrderDefaultFilters;
    _order = '';
    _groupBy = null;
    _startDateUnit = null;
    emit(MOListInitial());
  }

  /// Called when user taps to expand or collapse a grouped section in grouped view.
  /// Updates only the expanded state map without triggering new data fetch.
  Future<void> _onToggleGroupExpanded(
    ToggleGroupExpanded event,
    Emitter<MOListState> emit,
  ) async {
    if (state is MOListLoaded) {
      final current = state as MOListLoaded;
      final newExpanded = Map<String, bool>.from(current.groupExpanded);
      newExpanded[event.groupName] =
          !(current.groupExpanded[event.groupName] ?? true);
      emit(current.copyWith(groupExpanded: newExpanded));
    }
  }

  /// Triggered when user taps "Clear All" in filter sheet or reset button.
  /// Drops the search, every filter, the grouping and the date unit, and
  /// reloads fresh data from page 0.
  Future<void> _onClearFilters(ClearFilters event, Emitter<MOListState> emit) {
    _searchTerm = '';
    _filters = const [];
    _groupBy = null;
    _startDateUnit = null;
    return _load(emit, const FetchMOList(page: 0));
  }

  /// Puts the query back to what the list opens with — the default filter, no
  /// search, no grouping — and reloads from page 0.
  Future<void> _onRestoreDefaultFilters(
    RestoreDefaultFilters event,
    Emitter<MOListState> emit,
  ) {
    _searchTerm = '';
    _filters = manufacturingOrderDefaultFilters;
    _groupBy = null;
    _startDateUnit = null;
    return _load(emit, const FetchMOList(page: 0));
  }

  /// Fired when user applies new filters or changes grouping from the bottom
  /// sheet. What the sheet sends replaces the previous selection outright, so
  /// unticking everything or choosing "no grouping" really removes them; the
  /// search stays.
  Future<void> _onApplyFiltersAndGroupBy(
    ApplyFiltersAndGroupBy event,
    Emitter<MOListState> emit,
  ) {
    _filters = event.filters;
    _groupBy = event.groupBy;
    _startDateUnit = event.startDateUnit;
    return _load(emit, const FetchMOList(page: 0));
  }

  Future<void> _onFetchMOList(FetchMOList event, Emitter<MOListState> emit) {
    final search = event.searchTerm;
    if (search != null) _searchTerm = search;
    return _load(emit, event);
  }

  /// Loads [event]'s page of the held query and emits the outcome.
  Future<void> _load(Emitter<MOListState> emit, FetchMOList event) async {
    /// Captured before the first await: if the active account changes while
    /// this request is in flight, the response belongs to somebody else and
    /// must not be emitted.
    final generation = CompanySessionManager.identityGeneration;
    final request = ++_latest;

    // Copied now: the held query can change while the requests are away.
    final search = _searchTerm;
    final filters = _filters;
    final order = _order;
    final groupBy = _groupBy;
    final startDateUnit = _startDateUnit;

    bool stale() =>
        isClosed ||
        request != _latest ||
        generation != CompanySessionManager.identityGeneration;

    try {
      if (event.page == 0) emit(MOListLoading());

      String tz =
          event.userTz ??
          (await SharedPreferences.getInstance()).getString('userTimezone') ??
          'UTC';

      await _service.initializeClient();

      // Fetch metadata (total count) and actual paginated records
      final totalCount = await _service.fetchManufacturingOrdersCount(
        event.page,
        event.itemsPerPage,
        searchTerm: search,
        selectedFilters: filters,
      );

      final results = await _service.fetchManufacturingOrders(
        event.page,
        event.itemsPerPage,
        searchTerm: search,
        selectedFilters: filters,
        order: order.isEmpty ? null : order,
      );
      final typedItems = results.whereType<Map<String, dynamic>>().toList();

      var newState = MOListLoaded(
        moItems: typedItems,
        userTz: tz,
        currentPage: event.page,
        itemsPerPage: event.itemsPerPage,
        totalCount: totalCount,
        selectedFilters: filters,
        selectedGroupBy: groupBy,
        selectedStartDateUnit: startDateUnit,
      );

      // Apply grouping transformation if grouping is active
      if (groupBy != null && groupBy.isNotEmpty) {
        newState = newState.withGroupedData();
      }

      if (stale()) return;
      emit(newState);
    } catch (e) {
      if (stale()) return;
      emit(
        const MOListError(
          message: 'Failed to load manufacturing orders',
          catchError: true,
        ),
      );
    }
  }
}
