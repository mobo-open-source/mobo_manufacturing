import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_bloc.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_event.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_state.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/DashboardHome/service/dashboard_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';
import 'package:mobo_manufacturing_app/core/company/session/company_session_manager.dart';

import '../BoM/bom_fixtures.dart';

final _clock = DateTime(2026, 10, 15, 9, 0);

/// Whether a `search_count` of manufacturing orders is the delayed-orders card's
/// (its domain is the only one that mentions `delay_alert_date`).
bool _asksDelays(Map<String, dynamic> payload) =>
    '${(payload['args'] as List).first}'.contains('delay_alert_date');

/// Two work centers, as `search_read` of `mrp.workcenter` answers.
List<Map<String, dynamic>> _centers() => [
  {
    'id': 1,
    'name': 'Bench',
    'working_state': 'done',
    'workorder_count': 5,
    'workorder_ready_count': 3,
    'workorder_progress_count': 1,
    'workorder_late_count': 1,
    'oee': 80.0,
    'oee_target': 90.0,
  },
  {
    'id': 2,
    'name': 'Paint',
    'working_state': 'normal',
    'workorder_count': 0,
    'workorder_ready_count': 0,
    'workorder_progress_count': 0,
    'workorder_late_count': 0,
    'oee': 0.0,
    'oee_target': 90.0,
  },
];

/// A server on which every count is 7 and two work centers exist.
FakeOdoo _server() {
  final odoo = FakeOdoo();
  odoo.on('mrp.workcenter.fields_get', (_) => <String, dynamic>{});
  for (final model in ['mrp.production']) {
    odoo.on('$model.search_count', (_) => 7);
  }
  odoo.on('mrp.workcenter.search_read', (_) => _centers());
  odoo.on('mrp.production.search_read', (_) => <Map<String, dynamic>>[]);
  return odoo;
}

DashboardBloc _bloc(FakeOdoo odoo) => DashboardBloc(
  DashboardService(
    call: odoo.call,
    ensureOnline: () async {},
    now: () => _clock,
  ),
  clock: () => _clock,
);

/// Waits until [bloc] has finished a load: its last emit, which stamps the time,
/// comes after every card and the chart have answered.
Future<DashboardState> _settled(DashboardBloc bloc) => bloc.stream.firstWhere(
  (state) => state.started && !state.refreshing && state.updatedAt != null,
);

void main() {
  group('first load', () {
    test('starts empty and not started', () {
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      expect(bloc.state.started, isFalse);
      expect(bloc.state.metrics, isEmpty);
      expect(bloc.state.isLoading, isTrue);
    });

    test('puts every card to loading, then fills each', () async {
      final bloc = _bloc(_server());
      addTearDown(bloc.close);
      final states = <DashboardState>[];
      bloc.stream.listen(states.add);

      bloc.add(const DashboardStarted());
      final done = await _settled(bloc);

      expect(states.first.started, isTrue);
      for (final metric in DashboardMetric.values) {
        expect(states.first.valueOf(metric).loading, isTrue);
        expect(done.valueOf(metric), const MetricValue.loaded(7));
      }
      expect(done.workCenters.centers?.map((c) => c.name), ['Bench', 'Paint']);
      expect(done.workCenters.centers?.first.ready, 3);
      expect(done.updatedAt, _clock);
      expect(done.refreshing, isFalse);
    });

    test('asks for each number and the chart once', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      await _settled(bloc);

      final counts = odoo.methods.where((m) => m.endsWith('.search_count'));
      expect(counts, hasLength(DashboardMetric.values.length));
      expect(odoo.callsTo('mrp.workcenter.search_read'), hasLength(1));
    });

    test('a second start does nothing', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      await _settled(bloc);
      final calls = odoo.calls.length;

      bloc.add(const DashboardStarted());
      await Future<void>.delayed(Duration.zero);

      expect(odoo.calls.length, calls);
    });

    test('a failing request fails only its own card', () async {
      final odoo = _server();
      odoo.on(
        'mrp.production.search_count',
        (payload) => _asksDelays(payload) ? throw StateError('no access') : 7,
      );
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      final done = await _settled(bloc);

      expect(done.valueOf(DashboardMetric.delayedOrders).isFailed, isTrue);
      expect(done.valueOf(DashboardMetric.delayedOrders).error, isNotEmpty);
      for (final metric in DashboardMetric.values) {
        if (metric == DashboardMetric.delayedOrders) continue;
        expect(done.valueOf(metric), const MetricValue.loaded(7));
      }
      expect(done.allFailed, isFalse);
    });

    test('a failing chart does not hide the numbers', () async {
      final odoo = _server();
      odoo.on('mrp.workcenter.search_read', (_) => throw StateError('boom'));
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      final done = await _settled(bloc);

      expect(done.workCenters.isFailed, isTrue);
      expect(done.countOf(DashboardMetric.openOrders), 7);
    });

    test('offline says so in words, on every card', () async {
      final bloc = DashboardBloc(
        DashboardService(
          call: _server().call,
          ensureOnline: () async =>
              throw NoInternetException('No internet connection.'),
        ),
      );
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      final done = await _settled(bloc);

      expect(done.allFailed, isTrue);
      expect(done.firstError, contains('internet'));
    });
  });

  group('refresh', () {
    test('a silent refresh keeps the numbers on screen', () async {
      final bloc = _bloc(_server());
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);

      final states = <DashboardState>[];
      bloc.stream.listen(states.add);
      final done = Completer<void>();
      bloc.add(DashboardRefreshed(done: done, silent: true));
      await done.future;
      // The states are delivered to the listener a moment after they are emitted.
      await pumpEventQueue();

      expect(states.first.refreshing, isTrue);
      for (final state in states) {
        for (final metric in DashboardMetric.values) {
          // Never a loading block over a number nobody asked to renew.
          expect(state.valueOf(metric).loading, isFalse);
          expect(state.valueOf(metric).value, 7);
        }
        expect(state.workCenters.loading, isFalse);
      }
      expect(states.last.refreshing, isFalse);
    });

    test('a refresh asked for while another runs is not lost', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);

      // The first refresh is slow and answers with what was true before the
      // action; the action is done, and a second refresh is asked for.
      final slow = Completer<int>();
      var calls = 0;
      odoo.on('mrp.production.search_count', (_) {
        calls++;
        return calls <= 6 ? slow.future : 9;
      });
      final first = Completer<void>();
      final second = Completer<void>();
      bloc.add(DashboardRefreshed(done: first, silent: true));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      bloc.add(DashboardRefreshed(done: second, silent: true));
      slow.complete(7);
      await first.future;
      await second.future;
      await pumpEventQueue();

      // The last answer is the one after the last action.
      expect(bloc.state.countOf(DashboardMetric.openOrders), 9);
    });

    test('a pull to refresh puts every card to loading', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);

      final states = <DashboardState>[];
      bloc.stream.listen(states.add);
      odoo.on('mrp.production.search_count', (_) => 9);
      final done = Completer<void>();
      bloc.add(DashboardRefreshed(done: done));
      await done.future;
      await pumpEventQueue();

      final first = states.first;
      expect(first.refreshing, isTrue);
      for (final metric in DashboardMetric.values) {
        expect(first.valueOf(metric).loading, isTrue);
        // The old number is kept behind the block, for a failure to fall back on.
        expect(first.valueOf(metric).value, 7);
      }
      expect(first.workCenters.loading, isTrue);
      expect(first.workCenters.centers, isNotEmpty);

      // And the answers replace it.
      expect(states.last.refreshing, isFalse);
      expect(states.last.valueOf(DashboardMetric.openOrders).loading, isFalse);
      expect(states.last.countOf(DashboardMetric.openOrders), 9);
      expect(states.last.workCenters.loading, isFalse);
    });

    test('a refresh that fails keeps the number, marked as old', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);

      odoo.on(
        'mrp.production.search_count',
        (payload) => _asksDelays(payload)
            ? throw NoInternetException('No internet connection.')
            : 7,
      );
      final done = Completer<void>();
      bloc.add(DashboardRefreshed(done: done));
      await done.future;

      final value = bloc.state.valueOf(DashboardMetric.delayedOrders);
      expect(value.value, 7);
      expect(value.isStale, isTrue);
      expect(value.isFailed, isFalse);
      // The others, which still answered, are plainly fresh.
      expect(bloc.state.valueOf(DashboardMetric.draftOrders).isStale, isFalse);
    });

    test('a refresh that works again clears the mark', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);

      odoo.on('mrp.production.search_count', (_) => throw StateError('x'));
      var done = Completer<void>();
      bloc.add(DashboardRefreshed(done: done));
      await done.future;
      expect(bloc.state.valueOf(DashboardMetric.openOrders).isStale, isTrue);

      odoo.on('mrp.production.search_count', (_) => 9);
      done = Completer<void>();
      bloc.add(DashboardRefreshed(done: done));
      await done.future;

      expect(
        bloc.state.valueOf(DashboardMetric.openOrders),
        const MetricValue.loaded(9),
      );
    });

    test('before any load, a refresh is a first load', () async {
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      final done = Completer<void>();
      bloc.add(DashboardRefreshed(done: done));
      await done.future;

      expect(bloc.state.started, isTrue);
      expect(bloc.state.countOf(DashboardMetric.openOrders), 7);
    });
  });

  group('company and account changes', () {
    test('a reload drops the numbers of the other company', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);

      odoo.on('mrp.production.search_count', (_) => 2);
      final states = <DashboardState>[];
      bloc.stream.listen(states.add);
      bloc.add(const DashboardReloaded());
      await _settled(bloc);

      // The old company's numbers are not shown while the new ones load.
      expect(states.first.valueOf(DashboardMetric.openOrders).loading, isTrue);
      expect(
        states.first.valueOf(DashboardMetric.openOrders).hasValue,
        isFalse,
      );
      expect(bloc.state.countOf(DashboardMetric.openOrders), 2);
    });

    test('a reload before the dashboard was opened does nothing', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardReloaded());
      await Future<void>.delayed(Duration.zero);

      expect(odoo.calls, isEmpty);
      expect(bloc.state.started, isFalse);
    });

    test(
      'a reset empties it, and what was still on its way is dropped',
      () async {
        final odoo = _server();
        final slow = Completer<int>();
        odoo.on('mrp.production.search_count', (_) => slow.future);
        final bloc = _bloc(odoo);
        addTearDown(bloc.close);

        bloc.add(const DashboardStarted());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        bloc.add(const DashboardReset());
        slow.complete(99);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(bloc.state, const DashboardState.initial());
      },
    );

    test('an answer for the previous account is dropped', () async {
      final odoo = _server();
      final slow = Completer<int>();
      odoo.on('mrp.production.search_count', (_) => slow.future);
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // The account changes while a request is out.
      await CompanySessionManager.clearSessionCache();
      slow.complete(99);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state.countOf(DashboardMetric.openOrders), isNull);
      expect(bloc.state.valueOf(DashboardMetric.openOrders).loading, isTrue);
    });

    test('a reset forgets what it learned of the server', () async {
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);
      expect(odoo.callsTo('mrp.workcenter.fields_get'), hasLength(1));

      bloc.add(const DashboardReset());
      bloc.add(const DashboardStarted());
      await _settled(bloc);

      expect(odoo.callsTo('mrp.workcenter.fields_get'), hasLength(2));
    });
  });

  group('retry', () {
    test('asks again for one number, keeping the others', () async {
      final odoo = _server();
      var broken = true;
      odoo.on('mrp.production.search_count', (_) {
        if (broken) throw StateError('x');
        return 5;
      });
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);
      expect(bloc.state.valueOf(DashboardMetric.openOrders).isFailed, isTrue);
      final before = odoo.calls.length;

      broken = false;
      bloc.add(const DashboardMetricRetried(DashboardMetric.openOrders));
      await bloc.stream.firstWhere(
        (s) => s.valueOf(DashboardMetric.openOrders).hasValue,
      );

      expect(bloc.state.countOf(DashboardMetric.openOrders), 5);
      // One request for the one card, none for the rest.
      expect(odoo.calls.length - before, lessThanOrEqualTo(2));
    });

    test('a retry shows that it is trying', () async {
      final odoo = _server();
      odoo.on('mrp.production.search_count', (_) => throw StateError('x'));
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);

      final slow = Completer<int>();
      odoo.on('mrp.production.search_count', (_) => slow.future);
      bloc.add(const DashboardMetricRetried(DashboardMetric.openOrders));
      await bloc.stream.firstWhere(
        (s) => s.valueOf(DashboardMetric.openOrders).loading,
      );
      slow.complete(3);
      await bloc.stream.firstWhere(
        (s) => s.valueOf(DashboardMetric.openOrders).hasValue,
      );

      expect(bloc.state.countOf(DashboardMetric.openOrders), 3);
    });

    test('asks again for the work centers', () async {
      final odoo = _server();
      var broken = true;
      odoo.on('mrp.workcenter.search_read', (_) {
        if (broken) throw StateError('x');
        return [_centers().last];
      });
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);
      expect(bloc.state.workCenters.isFailed, isTrue);

      broken = false;
      bloc.add(const DashboardWorkCentersRetried());
      await bloc.stream.firstWhere((s) => s.workCenters.hasCenters);

      expect(bloc.state.workCenters.centers?.single.name, 'Paint');
      expect(bloc.state.workCenters.error, isNull);
    });
  });

  group('what the state says', () {
    test('everything failed is told apart from one card failing', () {
      final all = DashboardState(
        started: true,
        metrics: {
          for (final metric in DashboardMetric.values)
            metric: const MetricValue.failed('No internet'),
        },
        workCenters: const WorkCenterBoard(error: 'No internet'),
      );
      expect(all.allFailed, isTrue);
      expect(all.firstError, 'No internet');

      final one = all.withMetric(
        DashboardMetric.openOrders,
        const MetricValue.loaded(1),
      );
      expect(one.allFailed, isFalse);

      // A stale number is still a number: not "everything failed".
      final stale = DashboardState(
        started: true,
        metrics: {
          for (final metric in DashboardMetric.values)
            metric: const MetricValue.failed('No internet', previous: 4),
        },
        workCenters: const WorkCenterBoard(error: 'No internet'),
      );
      expect(stale.allFailed, isFalse);
    });

    test('an unknown metric reads as still loading', () {
      expect(
        const DashboardState.initial().valueOf(DashboardMetric.openOrders),
        const MetricValue.loading(),
      );
    });
  });
}
