import 'package:flutter_bloc/flutter_bloc.dart';
import '../../core/company/session/company_session_manager.dart';
import '../service/scrap_service.dart';
import '../model/scrap.dart';
import 'scrap_event.dart';
import 'scrap_state.dart';

/// BLoC responsible for managing the state of the Scrap list screen.
///
/// Handles:
/// - Loading paginated scrap items (stock.scrap) from Odoo
/// - Search, filtering (by status/product/date), and grouping
/// - Refresh, pagination, and group expand/collapse toggling
/// - Error handling and loading states
class ScrapBloc extends Bloc<ScrapEvent, ScrapState> {
  /// Fixed page size used for pagination
  static const int itemsPerPage = 40;

  /// What the list is narrowed by. Held here, not read back off the state: a
  /// state that is [ScrapLoading] — or one that came from a failed load — has
  /// nothing to read, and anything taken from it would silently be dropped.
  String _search = '';
  List<String> _statusFilters = const [];
  String? _groupBy;

  /// Counts the requests; an answer is only used if it is for the latest, so a
  /// slow answer for "ab" cannot replace the answer for "abc".
  int _latest = 0;

  final ScrapService Function() _serviceFactory;

  ScrapBloc({ScrapService Function()? serviceFactory})
    : _serviceFactory = serviceFactory ?? ScrapService.new,
      super(ScrapLoading()) {
    on<LoadScrapItems>(_onLoadScrapItems);
    on<RefreshScrap>(_onRefreshScrap);
    on<ApplyScrapFiltersAndGroup>(_onApplyFiltersAndGroup);
    on<ClearScrapFilters>(_onClearFilters);
    on<ToggleGroupExpanded>(_onToggleGroupExpanded);
    on<ResetScrap>(_onReset);
  }

  /// Clears all loaded scrap so nothing from the previous account can be shown.
  void _onReset(ResetScrap event, Emitter<ScrapState> emit) {
    _latest++;
    _search = '';
    _statusFilters = const [];
    _groupBy = null;
    emit(ScrapInitial());
  }

  /// Groups scrap items by the selected criteria (product, location, scrap location, MO, etc.).
  ///
  /// Returns a list of maps in format:
  /// ```dart
  /// [{'group': 'Product XYZ', 'items': [item1, item2, ...]}, ...]
  /// ```
  /// Returns empty list if no grouping is applied.
  List<Map<String, dynamic>> _groupScrapItems(
    List<ScrapItem> items,
    String? groupBy,
  ) {
    if (groupBy == null || groupBy.isEmpty) return [];

    final Map<String, List<ScrapItem>> groups = {};

    for (final item in items) {
      String key;

      switch (groupBy) {
        case 'product':
          key = item.product;
          break;
        case 'location':
          key = item.location;
          break;
        case 'scrap':
          key = item.scrapLocation;
          break;
        case 'mo':
          key = item.manufacturingOrder;
          break;
        default:
          key = 'Other';
      }

      groups.putIfAbsent(key, () => []).add(item);
    }

    return groups.entries.map((entry) {
      return {'group': entry.key, 'items': entry.value};
    }).toList();
  }

  /// Toggles the expanded/collapsed state of a specific group in grouped view.
  ///
  /// Only updates the `groupExpanded` map — does not trigger new data fetch.
  Future<void> _onToggleGroupExpanded(
    ToggleGroupExpanded event,
    Emitter<ScrapState> emit,
  ) async {
    if (state is ScrapLoaded) {
      final current = state as ScrapLoaded;
      final newExpanded = Map<String, bool>.from(current.groupExpanded);
      newExpanded[event.groupKey] = !(newExpanded[event.groupKey] ?? true);

      emit(current.copyWith(groupExpanded: newExpanded));
    }
  }

  /// Main handler for loading scrap items with pagination, search, filters, and grouping.
  Future<void> _onLoadScrapItems(
    LoadScrapItems event,
    Emitter<ScrapState> emit,
  ) {
    final search = event.search;
    if (search != null) _search = search;
    return _load(emit, event.page);
  }

  /// Loads [page] of the held query and emits the outcome.
  ///
  /// - Fetches data via `ScrapService`
  /// - Applies client-side grouping if requested
  /// - Emits `ScrapLoaded` on success, or on failure with `catchError` set
  Future<void> _load(Emitter<ScrapState> emit, int page) async {
    /// Captured before the first await: a response that arrives after the
    /// active account changed belongs to the previous user.
    final generation = CompanySessionManager.identityGeneration;
    final request = ++_latest;

    // Copied now: the held query can change while the request is away.
    final search = _search.isEmpty ? null : _search;
    final statusFilters = _statusFilters;
    final groupBy = _groupBy;

    bool stale() =>
        isClosed ||
        request != _latest ||
        generation != CompanySessionManager.identityGeneration;

    try {
      final scrapService = _serviceFactory();
      await scrapService.initializeClient();
      final (items, total) = await scrapService.loadScrap(
        page: page,
        search: search,
        filter: statusFilters,
        group: groupBy,
      );
      final grouped = _groupScrapItems(items, groupBy);
      if (stale()) return;
      emit(
        ScrapLoaded(
          items: items,
          groupedItems: grouped,
          totalCount: total,
          currentPage: page,
          search: search,
          statusFilters: statusFilters,
          groupBy: groupBy,
          groupExpanded: {},
        ),
      );
    } catch (e) {
      if (stale()) return;
      emit(
        ScrapLoaded(
          items: [],
          groupedItems: [],
          currentPage: page,
          totalCount: 0,
          search: search,
          statusFilters: statusFilters,
          groupBy: groupBy,
          catchError: true,
        ),
      );
    }
  }

  /// Refreshes the current page with existing filters/search/grouping.
  ///
  /// Useful for pull-to-refresh or after mutations (e.g. delete scrap).
  Future<void> _onRefreshScrap(RefreshScrap event, Emitter<ScrapState> emit) {
    final current = state;
    return _load(emit, current is ScrapLoaded ? current.currentPage : 0);
  }

  /// Applies new filters/grouping and resets pagination to page 0.
  ///
  /// What the sheet sends replaces the previous selection outright, so
  /// unticking everything or choosing "no grouping" really removes them; the
  /// search stays.
  Future<void> _onApplyFiltersAndGroup(
    ApplyScrapFiltersAndGroup event,
    Emitter<ScrapState> emit,
  ) {
    _statusFilters = event.statusFilters;
    _groupBy = event.groupBy;
    emit(ScrapLoading());
    return _load(emit, 0);
  }

  /// Clears the search, all filters and the grouping, then reloads from page 0.
  Future<void> _onClearFilters(
    ClearScrapFilters event,
    Emitter<ScrapState> emit,
  ) {
    _search = '';
    _statusFilters = const [];
    _groupBy = null;
    emit(ScrapLoading());
    return _load(emit, 0);
  }
}
