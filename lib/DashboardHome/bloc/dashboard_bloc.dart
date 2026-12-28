import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/company/session/company_session_manager.dart';
import '../../shared/utils/odoo_error.dart';
import '../model/dashboard_models.dart';
import '../service/dashboard_service.dart';
import 'dashboard_event.dart';
import 'dashboard_state.dart';

/// Loads the dashboard's numbers, each on its own.
///
/// Like the other lists it is created once, above the navigator, and outlives
/// the screen showing it, so every answer is checked on arrival: a newer load,
/// or a different account, makes an older answer worthless and it is dropped.
class DashboardBloc extends Bloc<DashboardEvent, DashboardState> {
  final DashboardService _service;
  final DateTime Function() _clock;

  /// Counts the loads; an answer is only used if it is for the latest.
  int _latest = 0;

  DashboardBloc(this._service, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      super(const DashboardState.initial()) {
    on<DashboardStarted>((event, emit) async {
      if (state.started) return;
      await _load(emit, _Load.fresh);
    });
    on<DashboardRefreshed>(_onRefreshed);
    on<DashboardReloaded>((event, emit) async {
      if (!state.started) return;
      await _load(emit, _Load.fresh);
    });
    on<DashboardMetricRetried>(_onMetricRetried);
    on<DashboardWorkCentersRetried>(_onWorkCentersRetried);
    on<DashboardAnalyticsRetried>(_onAnalyticsRetried);
    on<DashboardReset>((event, emit) {
      _latest++;
      _service.resetCache();
      emit(const DashboardState.initial());
    });
  }

  bool _stale(int request, int generation) =>
      isClosed ||
      request != _latest ||
      generation != CompanySessionManager.identityGeneration;

  /// Asks for every number at once and emits each as it arrives.
  ///
  /// How the cards look while it waits is [kind]'s: see [_Load].
  Future<void> _load(Emitter<DashboardState> emit, _Load kind) async {
    final request = ++_latest;

    /// Captured before the first await: an answer that arrives after the
    /// active account changed belongs to the previous user.
    final generation = CompanySessionManager.identityGeneration;

    final current = state;
    emit(switch (kind) {
      // Another company's numbers are not the answer to this question: nothing
      // is kept, everything is loading.
      _Load.fresh => DashboardState(
        metrics: {
          for (final metric in DashboardMetric.values)
            metric: const MetricValue.loading(),
        },
        started: true,
      ),
      // Every card is a loading block; the old number stays behind it, to fall
      // back on if the answer does not come.
      _Load.refresh => current.copyWith(
        refreshing: true,
        metrics: {
          for (final metric in DashboardMetric.values)
            metric: MetricValue(value: current.countOf(metric), loading: true),
        },
        workCenters: WorkCenterBoard(
          centers: current.workCenters.centers,
          loading: true,
        ),
        analytics: AnalyticsBoard(
          analytics: current.analytics.analytics,
          loading: true,
        ),
      ),
      // The numbers stay as they are, on screen.
      _Load.silent => current.copyWith(refreshing: true),
    });

    await Future.wait([
      for (final metric in DashboardMetric.values)
        _fetchMetric(metric, request, generation, emit),
      _fetchWorkCenters(request, generation, emit),
      _fetchAnalytics(request, generation, emit),
    ]);
    if (_stale(request, generation)) return;

    emit(state.copyWith(refreshing: false, updatedAt: _clock()));
  }

  Future<void> _fetchMetric(
    DashboardMetric metric,
    int request,
    int generation,
    Emitter<DashboardState> emit,
  ) async {
    try {
      final count = await _service.count(metric);
      if (_stale(request, generation)) return;
      emit(state.withMetric(metric, MetricValue.loaded(count)));
    } catch (error) {
      if (_stale(request, generation)) return;
      emit(
        state.withMetric(
          metric,
          MetricValue.failed(
            odooErrorMessage(error, fallback: 'Could not load this number.'),
            // A refresh that fails keeps what it knew, marked as stale.
            previous: state.valueOf(metric).value,
          ),
        ),
      );
    }
  }

  Future<void> _fetchWorkCenters(
    int request,
    int generation,
    Emitter<DashboardState> emit,
  ) async {
    try {
      final centers = await _service.workCenters();
      if (_stale(request, generation)) return;
      emit(state.copyWith(workCenters: WorkCenterBoard(centers: centers)));
    } catch (error) {
      if (_stale(request, generation)) return;
      emit(
        state.copyWith(
          workCenters: WorkCenterBoard(
            centers: state.workCenters.centers,
            error: odooErrorMessage(
              error,
              fallback: 'Could not load the work centers.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _fetchAnalytics(
    int request,
    int generation,
    Emitter<DashboardState> emit,
  ) async {
    try {
      final analytics = await _service.analytics();
      if (_stale(request, generation)) return;
      emit(state.copyWith(analytics: AnalyticsBoard(analytics: analytics)));
    } catch (error) {
      if (_stale(request, generation)) return;
      emit(
        state.copyWith(
          // A refresh that fails keeps the charts it had.
          analytics: AnalyticsBoard(
            analytics: state.analytics.analytics,
            error: odooErrorMessage(
              error,
              fallback: 'Could not load the charts.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _onRefreshed(
    DashboardRefreshed event,
    Emitter<DashboardState> emit,
  ) async {
    try {
      await _load(
        emit,
        !state.started
            ? _Load.fresh
            : (event.silent ? _Load.silent : _Load.refresh),
      );
    } finally {
      final done = event.done;
      if (done != null && !done.isCompleted) done.complete();
    }
  }

  Future<void> _onMetricRetried(
    DashboardMetricRetried event,
    Emitter<DashboardState> emit,
  ) async {
    final generation = CompanySessionManager.identityGeneration;
    final request = _latest;
    emit(
      state.withMetric(
        event.metric,
        MetricValue(value: state.valueOf(event.metric).value, loading: true),
      ),
    );
    await _fetchMetric(event.metric, request, generation, emit);
  }

  Future<void> _onWorkCentersRetried(
    DashboardWorkCentersRetried event,
    Emitter<DashboardState> emit,
  ) async {
    final generation = CompanySessionManager.identityGeneration;
    final request = _latest;
    emit(
      state.copyWith(
        workCenters: WorkCenterBoard(
          centers: state.workCenters.centers,
          loading: true,
        ),
      ),
    );
    await _fetchWorkCenters(request, generation, emit);
  }

  Future<void> _onAnalyticsRetried(
    DashboardAnalyticsRetried event,
    Emitter<DashboardState> emit,
  ) async {
    final generation = CompanySessionManager.identityGeneration;
    final request = _latest;
    emit(
      state.copyWith(
        analytics: AnalyticsBoard(
          analytics: state.analytics.analytics,
          loading: true,
        ),
      ),
    );
    await _fetchAnalytics(request, generation, emit);
  }
}

/// What the cards do while the numbers are asked for again.
enum _Load {
  /// Nothing is known: every card is loading, the old numbers are dropped.
  fresh,

  /// Asked for by the user: every card is a loading block, the old numbers kept
  /// out of sight as a fallback.
  refresh,

  /// Done on the dashboard's own account: the numbers stay on screen.
  silent,
}
