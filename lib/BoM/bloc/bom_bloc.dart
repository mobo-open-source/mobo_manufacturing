import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/company/session/company_session_manager.dart';
import '../../shared/utils/odoo_error.dart';
import '../service/bom_service.dart';
import 'bom_event.dart';
import 'bom_state.dart';

/// Manages the Bill of Materials list: paging, search, filters, grouping, and
/// what to show while a page loads or when it cannot.
///
/// Like the other lists it is created once, above the navigator, and outlives
/// the screen showing it. So every fetch checks, when it returns, that nothing
/// moved on while it was away — a newer request, or a different account — and
/// drops its answer if it did.
class BomBloc extends Bloc<BomEvent, BomState> {
  final BomService _service;

  /// Counts the requests; an answer is only used if it is for the latest.
  ///
  /// Typing in the search box fires a request per pause, and answers do not
  /// always arrive in the order they were asked for: without this, a slow
  /// answer for "ab" could replace the answer for "abc".
  int _latest = 0;

  BomBloc(this._service) : super(const BomInitial()) {
    on<BomStarted>((event, emit) => _load(emit, const BomQuery()));
    on<BomPageRequested>(
      (event, emit) => _load(emit, state.query.copyWith(page: event.page)),
    );
    on<BomSearchChanged>(
      (event, emit) =>
          _load(emit, state.query.copyWith(search: event.search, page: 0)),
    );
    on<BomFiltersApplied>(
      (event, emit) => _load(
        emit,
        BomQuery(
          search: state.query.search,
          types: event.types,
          archivedOnly: event.archivedOnly,
          groupBy: event.groupBy,
        ),
      ),
    );
    on<BomFiltersCleared>(
      (event, emit) => _load(emit, BomQuery(search: state.query.search)),
    );
    on<BomRefreshed>(_onRefreshed);
    on<BomRetried>((event, emit) => _load(emit, state.query));
    on<BomReloaded>((event, emit) {
      if (state is BomInitial) return Future<void>.value();
      return _load(emit, state.query.copyWith(page: 0));
    });
    on<BomGroupToggled>(_onGroupToggled);
    on<BomReset>((event, emit) {
      _latest++;
      emit(const BomInitial());
    });
  }

  /// Fetches [query] and emits the outcome.
  ///
  /// [silent] keeps the current list on screen instead of replacing it with
  /// the loading state — for a refresh, which should not flash a skeleton over
  /// rows the user is looking at.
  Future<void> _load(
    Emitter<BomState> emit,
    BomQuery query, {
    bool silent = false,
  }) async {
    final request = ++_latest;

    /// Captured before the first await: an answer that arrives after the
    /// active account changed belongs to the previous user.
    final generation = CompanySessionManager.identityGeneration;

    final current = state;
    final previous = current is BomLoaded
        ? current
        : (current is BomLoading ? current.previous : null);

    if (!silent) emit(BomLoading(query, previous: previous));

    try {
      final page = await _service.loadBoms(
        page: query.page,
        search: query.search,
        types: query.types,
        archivedOnly: query.archivedOnly,
        groupBy: query.groupBy,
      );
      if (_stale(request, generation)) return;

      emit(
        BomLoaded(
          query: query,
          items: page.items,
          total: page.total,
          // A group the user collapsed stays collapsed through a refresh of
          // the same grouping.
          groupExpanded:
              previous != null && previous.query.groupBy == query.groupBy
              ? previous.groupExpanded
              : const {},
        ),
      );
    } catch (error) {
      if (_stale(request, generation)) return;

      final message = odooErrorMessage(
        error,
        fallback: 'Could not load the bills of materials. Please try again.',
      );
      final onScreen = state;
      if (silent && onScreen is BomLoaded) {
        // The rows are still good: keep them and say why they are not fresh.
        emit(
          onScreen.copyWith(
            refreshError: message,
            refreshFailures: onScreen.refreshFailures + 1,
          ),
        );
      } else {
        emit(BomFailure(query, message));
      }
    }
  }

  bool _stale(int request, int generation) =>
      isClosed ||
      request != _latest ||
      generation != CompanySessionManager.identityGeneration;

  Future<void> _onRefreshed(BomRefreshed event, Emitter<BomState> emit) async {
    try {
      await _load(emit, state.query, silent: state is BomLoaded);
    } finally {
      final done = event.done;
      if (done != null && !done.isCompleted) done.complete();
    }
  }

  void _onGroupToggled(BomGroupToggled event, Emitter<BomState> emit) {
    final current = state;
    if (current is! BomLoaded) return;
    final expanded = Map<String, bool>.from(current.groupExpanded);
    expanded[event.group] = !(expanded[event.group] ?? true);
    emit(current.copyWith(groupExpanded: expanded));
  }
}
