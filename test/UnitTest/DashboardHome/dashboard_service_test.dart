import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/DashboardHome/service/dashboard_service.dart';
import 'package:mobo_manufacturing_app/MO/services/mo_filters.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';

import '../BoM/bom_fixtures.dart';

final _now = DateTime(2026, 10, 15, 10, 30);

/// `kanban_dashboard_graph` as Odoo 18+ computes it.
String _graph({bool sample = false}) => jsonEncode([
  {
    'is_sample_data': sample,
    'labels': ['1 - 7 Oct', 'This Week', '15 - 21 Oct'],
    'values': [
      [8.0, 20.0, 12.0],
      40.0,
      [0.0, 4.5, 0.0],
    ],
  },
]);

Map<String, dynamic> _center(
  int id,
  String name, {
  String state = 'normal',
  int count = 0,
  int ready = 0,
  int progress = 0,
  int late = 0,
  double oee = 0,
  double target = 90,
  dynamic graph,
}) => {
  'id': id,
  'name': name,
  'working_state': state,
  'workorder_count': count,
  'workorder_ready_count': ready,
  'workorder_progress_count': progress,
  'workorder_late_count': late,
  'oee': oee,
  'oee_target': target,
  'kanban_dashboard_graph': ?graph,
};

/// A server: every count is 7. [hasGraph] is whether `mrp.workcenter` has the
/// weekly load field (Odoo 18 on; 17 not).
FakeOdoo _server({bool hasGraph = true}) {
  final odoo = FakeOdoo();
  for (final model in ['mrp.production']) {
    odoo.on('$model.search_count', (_) => 7);
  }
  odoo.on(
    'mrp.workcenter.fields_get',
    (_) => hasGraph
        ? {
            'kanban_dashboard_graph': {'type': 'text'},
          }
        : <String, dynamic>{},
  );
  odoo.on('mrp.workcenter.search_read', (_) => <dynamic>[]);
  return odoo;
}

DashboardService _service(
  FakeOdoo odoo, {
  Future<void> Function()? ensureOnline,
  Duration? timeout,
}) => DashboardService(
  call: odoo.call,
  ensureOnline: ensureOnline ?? () async {},
  now: () => _now,
  timeout: timeout,
);

dynamic _domainOf(FakeOdoo odoo, String call) => odoo.argsOf(call).first;

/// What a manufacturing order card counts: the orders Odoo's action lists, that
/// pass the card's filters.
List<dynamic> _cardDomain(List<String> filters, {bool hasIsDelayed = false}) =>
    [
      ...manufacturingOrderBaseDomain,
      ...manufacturingOrderFilterDomain(
        filters,
        now: _now,
        hasIsDelayed: hasIsDelayed,
      ),
    ];

void main() {
  group('a card counts the rows its list shows', () {
    test('open orders are the draft, confirmed and in progress ones, not '
        'the orders to close', () {
      expect(DashboardMetric.openOrders.link.filters, [
        'draft',
        'confirm',
        'progress',
      ]);
      expect(_cardDomain(DashboardMetric.openOrders.link.filters), [
        ['picking_type_id.active', '=', true],
        '|',
        '|',
        ['state', '=', 'draft'],
        ['state', '=', 'confirmed'],
        ['state', '=', 'progress'],
      ]);
    });

    test('manufacturing order cards use the list filter', () async {
      final odoo = _server();
      final service = _service(odoo);

      expect(await service.count(DashboardMetric.openOrders), 7);
      expect(
        _domainOf(odoo, 'mrp.production.search_count'),
        _cardDomain(['draft', 'confirm', 'progress']),
      );

      await service.count(DashboardMetric.delayedOrders);
      expect(odoo.callsTo('mrp.production.search_count').last['args'], [
        _cardDomain(['delays']),
      ]);
    });

    test('the delayed card follows Odoo 18+\'s is_delayed when the server has '
        'it', () async {
      final odoo = _server();
      odoo.on(
        'mrp.production.fields_get',
        (_) => {
          'is_delayed': {'type': 'boolean'},
        },
      );

      await _service(odoo).count(DashboardMetric.delayedOrders);

      expect(odoo.callsTo('mrp.production.search_count').last['args'], [
        [
          ['picking_type_id.active', '=', true],
          '|',
          ['delay_alert_date', '!=', false],
          ['is_delayed', '=', true],
        ],
      ]);
    });

    test('every manufacturing order card leaves out the orders of an archived '
        'operation type, as Odoo\'s own list does', () async {
      for (final metric in DashboardMetric.values) {
        if (metric.link.tab != DashboardTab.manufacturingOrders) continue;
        final odoo = _server();

        await _service(odoo).count(metric);

        expect(
          _domainOf(odoo, 'mrp.production.search_count'),
          contains(equals(['picking_type_id.active', '=', true])),
          reason: '${metric.name} counts the orders of an archived type',
        );
      }
    });

    test(
      'the delayed card keeps Odoo 17\'s rule on a server without it',
      () async {
        final odoo = _server();
        odoo.on('mrp.production.fields_get', (_) => <String, dynamic>{});

        await _service(odoo).count(DashboardMetric.delayedOrders);

        expect(odoo.callsTo('mrp.production.search_count').last['args'], [
          _cardDomain(['delays']),
        ]);
      },
    );

    test('other cards never ask the server about is_delayed', () async {
      final odoo = _server();

      await _service(odoo).count(DashboardMetric.openOrders);

      expect(odoo.callsTo('mrp.production.fields_get'), isEmpty);
    });

    test('every manufacturing order card maps to a filter the list knows', () {
      for (final metric in DashboardMetric.values) {
        if (metric.link.tab != DashboardTab.manufacturingOrders) continue;
        expect(
          manufacturingOrderFilterDomain(metric.link.filters, now: _now),
          isNotEmpty,
          reason: '${metric.name} opens a filter the list does not have',
        );
      }
    });

    test('a metric is the list count, not a record read', () async {
      final odoo = _server();
      await _service(odoo).count(DashboardMetric.draftOrders);

      expect(odoo.methods, ['mrp.production.search_count']);
    });

    test('only manufacturing orders are counted', () {
      for (final metric in DashboardMetric.values) {
        expect(metric.link.tab, isNot(DashboardTab.workOrders));
      }
    });
  });

  group('failures', () {
    test('offline fails at once, with no request', () async {
      final odoo = _server();
      final service = _service(
        odoo,
        ensureOnline: () async =>
            throw NoInternetException('No internet connection.'),
      );

      await expectLater(
        service.count(DashboardMetric.openOrders),
        throwsA(isA<NoInternetException>()),
      );
      await expectLater(
        service.workCenters(),
        throwsA(isA<NoInternetException>()),
      );
      expect(odoo.calls, isEmpty);
    });

    test('a stalled request gives up', () async {
      final odoo = _server();
      odoo.on(
        'mrp.production.search_count',
        (_) => Completer<int>().future, // never answered
      );
      final service = _service(odoo, timeout: const Duration(milliseconds: 20));

      await expectLater(
        service.count(DashboardMetric.openOrders),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('an answer that is not a number is an error, not a zero', () async {
      final odoo = _server();
      odoo.on('mrp.production.search_count', (_) => 'oops');

      await expectLater(
        _service(odoo).count(DashboardMetric.openOrders),
        throwsStateError,
      );
    });
  });

  group('work centers, as Odoo\'s overview shows them', () {
    test(
      'reads the fields of the overview card, in the center order',
      () async {
        final odoo = _server();
        await _service(odoo).workCenters();

        final kwargs = odoo.kwargsOf('mrp.workcenter.search_read');
        expect(kwargs['fields'], [
          'name',
          'working_state',
          'workorder_count',
          'workorder_ready_count',
          'workorder_progress_count',
          'workorder_late_count',
          'oee',
          'oee_target',
          'kanban_dashboard_graph',
        ]);
        expect(kwargs['order'], 'sequence, id');
        expect(kwargs['limit'], DashboardService.workCenterLimit);
        // Every work center, active ones: Odoo's own default.
        expect(_domainOf(odoo, 'mrp.workcenter.search_read'), isEmpty);
      },
    );

    test('is Odoo\'s own numbers: status, counts and OEE', () async {
      final odoo = _server();
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => [
          _center(
            1,
            'Assembly',
            state: 'done',
            count: 9,
            ready: 4,
            progress: 2,
            late: 1,
            oee: 87.6,
            target: 90,
            graph: _graph(),
          ),
          _center(2, 'Paint', state: 'blocked', count: 3),
          _center(3, 'Packing'),
        ],
      );

      final centers = await _service(odoo).workCenters();

      expect(centers.map((c) => c.name), ['Assembly', 'Paint', 'Packing']);

      final assembly = centers[0];
      expect(assembly.id, 1);
      expect(assembly.state, WorkCenterState.running);
      expect(assembly.total, 9);
      expect(assembly.ready, 4);
      expect(assembly.inProgress, 2);
      expect(assembly.late, 1);
      expect(assembly.oee, 87.6);
      expect(assembly.oeeTarget, 90);
      expect(assembly.belowTarget, isTrue);
      expect(assembly.graph, isNotNull);

      expect(centers[1].state, WorkCenterState.blocked);
      expect(centers[2].state, WorkCenterState.idle);
      expect(centers[2].total, 0);
      expect(centers[2].graph, isNull);
    });

    test('the working state maps as Odoo labels it', () {
      expect(WorkCenterState.fromOdoo('normal'), WorkCenterState.idle);
      expect(WorkCenterState.fromOdoo('done'), WorkCenterState.running);
      expect(WorkCenterState.fromOdoo('blocked'), WorkCenterState.blocked);
      expect(WorkCenterState.fromOdoo(false), WorkCenterState.idle);
      expect(WorkCenterState.fromOdoo(null), WorkCenterState.idle);
    });

    test('OEE is below target only when there is a target to miss', () {
      const base = WorkCenterOverview(id: 1, name: 'A');
      expect(base.belowTarget, isFalse);
      expect(
        const WorkCenterOverview(
          id: 1,
          name: 'A',
          oee: 95,
          oeeTarget: 90,
        ).belowTarget,
        isFalse,
      );
      expect(
        const WorkCenterOverview(
          id: 1,
          name: 'A',
          oee: 50,
          oeeTarget: 0,
        ).belowTarget,
        isFalse,
      );
    });

    test('asks for the weekly load only where the server has it', () async {
      final v17 = _server(hasGraph: false);
      await _service(v17).workCenters();
      expect(
        v17.kwargsOf('mrp.workcenter.search_read')['fields'],
        isNot(contains('kanban_dashboard_graph')),
      );

      final v18 = _server();
      await _service(v18).workCenters();
      expect(
        v18.kwargsOf('mrp.workcenter.search_read')['fields'],
        contains('kanban_dashboard_graph'),
      );
    });

    test('whether it has the graph is asked once', () async {
      final odoo = _server();
      final service = _service(odoo);

      await service.workCenters();
      await service.workCenters();

      expect(odoo.callsTo('mrp.workcenter.fields_get'), hasLength(1));
      expect(odoo.callsTo('mrp.workcenter.search_read'), hasLength(2));
    });

    test('a failed probe is not remembered', () async {
      final odoo = _server();
      var failures = 1;
      odoo.on('mrp.workcenter.fields_get', (_) {
        if (failures-- > 0) throw StateError('boom');
        return {
          'kanban_dashboard_graph': {'type': 'text'},
        };
      });
      final service = _service(odoo);

      await expectLater(service.workCenters(), throwsStateError);
      // The next refresh asks again instead of using a guess.
      await service.workCenters();
      expect(
        odoo.kwargsOf('mrp.workcenter.search_read')['fields'],
        contains('kanban_dashboard_graph'),
      );
    });

    test('resetCache asks the server again', () async {
      final odoo = _server();
      final service = _service(odoo);

      await service.workCenters();
      service.resetCache();
      await service.workCenters();

      expect(odoo.callsTo('mrp.workcenter.fields_get'), hasLength(2));
    });

    test('a work center with no name still gets a label', () async {
      final odoo = _server();
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => [_center(3, 'x')..['name'] = false],
      );

      expect((await _service(odoo).workCenters()).single.name, 'Work center 3');
    });

    test('rows that are not work centers are skipped, never a crash', () async {
      final odoo = _server();
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => [
          _center(1, 'Bench'),
          'not a row',
          {'name': 'No id'},
          _center(2, 'Weld')..['workorder_count'] = false,
        ],
      );

      final centers = await _service(odoo).workCenters();

      expect(centers.map((c) => c.name), ['Bench', 'Weld']);
      // `false` is how Odoo says "nothing".
      expect(centers.last.total, 0);
    });

    test('none is an empty list', () async {
      expect(await _service(_server()).workCenters(), isEmpty);
    });

    test('a failure is the caller\'s to show', () async {
      final odoo = _server();
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => throw StateError('no access'),
      );

      await expectLater(_service(odoo).workCenters(), throwsStateError);
    });
  });

  group('the weekly load graph', () {
    test('is read from Odoo\'s JSON', () {
      final graph = WorkCenterLoadGraph.parse(_graph());

      expect(graph?.labels, ['1 - 7 Oct', 'This Week', '15 - 21 Oct']);
      expect(graph?.load, [8.0, 20.0, 12.0]);
      expect(graph?.excess, [0.0, 4.5, 0.0]);
      expect(graph?.limit, 40.0);
      // The busiest week counts what is over capacity as well.
      expect(graph?.peak, 24.5);
    });

    test('whole numbers are accepted as hours', () {
      final graph = WorkCenterLoadGraph.parse(
        jsonEncode([
          {
            'is_sample_data': false,
            'labels': ['A'],
            'values': [
              [3],
              40,
              [0],
            ],
          },
        ]),
      );

      expect(graph?.load, [3.0]);
      expect(graph?.limit, 40.0);
    });

    test('Odoo\'s sample drawing is not shown as if it were real', () {
      expect(WorkCenterLoadGraph.parse(_graph(sample: true)), isNull);
    });

    test('anything unreadable is no graph', () {
      for (final raw in [
        null,
        false,
        '',
        'not json',
        '{}',
        '[]',
        '[1]',
        '[{"labels": []}]',
        jsonEncode([
          {
            'is_sample_data': false,
            'labels': ['A', 'B'],
            'values': [
              [1],
              40,
              [0],
            ],
          },
        ]),
        jsonEncode([
          {
            'is_sample_data': false,
            'labels': ['A'],
            'values': [
              ['x'],
              40,
              [0],
            ],
          },
        ]),
        jsonEncode([
          {
            'is_sample_data': false,
            'labels': ['A'],
            'values': [
              [1],
              'forty',
              [0],
            ],
          },
        ]),
      ]) {
        expect(WorkCenterLoadGraph.parse(raw), isNull, reason: '$raw');
      }
    });
  });

  group('the cards', () {
    test('every card belongs to a section and has a destination', () {
      for (final metric in DashboardMetric.values) {
        expect(metric.title, isNotEmpty);
        expect(metric.hint, isNotEmpty);
        expect(DashboardMetric.of(metric.section), contains(metric));
      }
      for (final section in DashboardSection.values) {
        expect(DashboardMetric.of(section), isNotEmpty);
      }
    });
  });
}
