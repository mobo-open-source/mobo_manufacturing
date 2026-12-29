import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/company/session/company_session_manager.dart';
import '../../shared/utils/odoo_error.dart';
import '../service/work_center_service.dart';
import 'work_center_event.dart';
import 'work_center_state.dart';

/// Manages the Work Centers list: paging, search, filters, grouping, and what
/// to show while a page loads or when it cannot.
///
/// Every fetch checks, when it returns, that nothing moved on while it was away
/// — a newer request, or a different account — and drops its answer if it did.
class WorkCenterBloc extends Bloc<WorkCenterEvent, WorkCenterListState> {
  final WorkCenterService _service;

  /// Counts the requests; an answer is only used if it is for the latest.
  ///
  /// Typing in the search box fires a request per pause, and answers do not
  /// always arrive in the order they were asked for: without this, a slow
  /// answer for "ab" could replace the answer for "abc".
  int _latest = 0;

  WorkCenterBloc(this._service) : super(const WorkCenterListInitial()) {
    on<WorkCentersStarted>(
      (event, emit) => _load(emit, const WorkCenterQuery()),
    );
    on<WorkCentersPageRequested>(
      (event, emit) => _load(emit, state.query.copyWith(page: event.page)),
    );
    on<WorkCentersSearchChanged>(
      (event, emit) =>
          _load(emit, state.query.copyWith(search: event.search, page: 0)),
    );
    on<WorkCentersFiltersApplied>(
      (event, emit) => _load(
        emit,
        WorkCenterQuery(
          search: state.query.search,
          states: event.states,
          tagIds: event.tagIds,
          archivedOnly: event.archivedOnly,
          groupBy: event.groupBy,
        ),
      ),
    );
    on<WorkCentersFiltersCleared>(
      (event, emit) => _load(emit, WorkCenterQuery(search: state.query.search)),
    );
    on<WorkCentersRefreshed>(_onRefreshed);
    on<WorkCentersRetried>((event, emit) => _load(emit, state.query));
    on<WorkCentersGroupToggled>(_onGroupToggled);
  }

  /// Fetches [query] and emits the outcome.
  ///
  /// [silent] keeps the current list on screen instead of replacing it with
  /// the loading state — for a refresh, which should not flash a placeholder
  /// over rows the user is looking at.
  Future<void> _load(
    Emitter<WorkCenterListState> emit,
    WorkCenterQuery query, {
    bool silent = false,
  }) async {
    final request = ++_latest;

    /// Captured before the first await: an answer that arrives after the
    /// active account changed belongs to the previous user.
    final generation = CompanySessionManager.identityGeneration;

    final current = state;
    final previous = current is WorkCenterListLoaded
        ? current
        : (current is WorkCenterListLoading ? current.previous : null);

    if (!silent) emit(WorkCenterListLoading(query, previous: previous));

    try {
      final page = await _service.loadWorkCenters(
        page: query.page,
        search: query.search,
        states: query.states,
        tagIds: query.tagIds,
        archivedOnly: query.archivedOnly,
        groupBy: query.groupBy,
      );
      if (_stale(request, generation)) return;

      emit(
        WorkCenterListLoaded(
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
        fallback: 'Could not load the work centers. Please try again.',
      );
      final onScreen = state;
      if (silent && onScreen is WorkCenterListLoaded) {
        // The rows are still good: keep them and say why they are not fresh.
        emit(
          onScreen.copyWith(
            refreshError: message,
            refreshFailures: onScreen.refreshFailures + 1,
          ),
        );
      } else {
        emit(WorkCenterListFailure(query, message));
      }
    }
  }

  bool _stale(int request, int generation) =>
      isClosed ||
      request != _latest ||
      generation != CompanySessionManager.identityGeneration;

  Future<void> _onRefreshed(
    WorkCentersRefreshed event,
    Emitter<WorkCenterListState> emit,
  ) async {
    try {
      await _load(emit, state.query, silent: state is WorkCenterListLoaded);
    } finally {
      final done = event.done;
      if (done != null && !done.isCompleted) done.complete();
    }
  }

  void _onGroupToggled(
    WorkCentersGroupToggled event,
    Emitter<WorkCenterListState> emit,
  ) {
    final current = state;
    if (current is! WorkCenterListLoaded) return;
    final expanded = Map<String, bool>.from(current.groupExpanded);
    expanded[event.group] = !(expanded[event.group] ?? true);
    emit(current.copyWith(groupExpanded: expanded));
  }
}
