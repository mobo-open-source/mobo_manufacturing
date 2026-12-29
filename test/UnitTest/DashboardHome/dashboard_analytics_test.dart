import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_bloc.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_event.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_state.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/DashboardHome/service/dashboard_service.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_analytics.dart';

import '../BoM/bom_fixtures.dart';
import '../BoM/bom_harness.dart';

final _now = DateTime(2026, 10, 16, 9, 0);

/// A finished order, `finished` given in the device's own time zone (Odoo
/// answers in UTC, so it is converted the way the server would send it).
Map<String, dynamic> _order(
  int product,
  String name,
  double qty,
  DateTime finished,
) {
  final utc = finished.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return {
    'product_id': [product, name],
    'qty_produced': qty,
    'date_finished':
        '${utc.year}-${two(utc.month)}-${two(utc.day)} '
        '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}',
  };
}

FakeOdoo _server(List<Map<String, dynamic>> Function() orders) {
  final odoo = FakeOdoo();
  odoo.on('mrp.workcenter.fields_get', (_) => <String, dynamic>{});
  odoo.on('mrp.production.search_count', (_) => 3);
  odoo.on('mrp.workcenter.search_read', (_) => <Map<String, dynamic>>[]);
  odoo.on('mrp.production.search_read', (_) => orders());
  return odoo;
}

DashboardBloc _bloc(FakeOdoo odoo) => DashboardBloc(
  DashboardService(call: odoo.call, ensureOnline: () async {}, now: () => _now),
  clock: () => _now,
);

Future<DashboardState> _settled(DashboardBloc bloc) => bloc.stream.firstWhere(
  (state) => state.started && !state.refreshing && state.updatedAt != null,
);

void main() {
  group('ProductionAnalytics.fromRows', () {
    test('has one entry for each of the last seven days, empty ones too', () {
      final analytics = ProductionAnalytics.fromRows([
        _order(1, 'Table', 5, DateTime(2026, 10, 16, 8)),
        _order(1, 'Table', 3, DateTime(2026, 10, 16, 11)),
        _order(2, 'Chair', 4, DateTime(2026, 10, 12, 15)),
      ], now: _now);

      expect(analytics.trend, hasLength(7));
      expect(analytics.trend.first.day, DateTime(2026, 10, 10));
      expect(analytics.trend.last.day, DateTime(2026, 10, 16));
      expect(analytics.trend.last.quantity, 8);
      expect(analytics.trend.last.orders, 2);
      expect(analytics.trend[2].quantity, 4);
      expect(analytics.trend.first.quantity, 0);
    });

    test('a day is the user\'s own, not UTC\'s', () {
      // Late evening local time can already be the next day in UTC.
      final analytics = ProductionAnalytics.fromRows([
        _order(1, 'Table', 2, DateTime(2026, 10, 15, 23, 30)),
      ], now: _now);

      expect(analytics.trend[5].day, DateTime(2026, 10, 15));
      expect(analytics.trend[5].quantity, 2);
      expect(analytics.trend.last.quantity, 0);
    });

    test('top products are the most produced, over the whole month', () {
      final analytics = ProductionAnalytics.fromRows([
        _order(1, 'Table', 5, DateTime(2026, 10, 1, 10)),
        _order(2, 'Chair', 20, DateTime(2026, 9, 20, 10)),
        _order(1, 'Table', 6, DateTime(2026, 10, 16, 10)),
        _order(3, 'Lamp', 1, DateTime(2026, 10, 5, 10)),
      ], now: _now);

      expect(analytics.topProducts.map((p) => p.name), [
        'Chair',
        'Table',
        'Lamp',
      ]);
      expect(analytics.topProducts[1].quantity, 11);
      expect(analytics.topProducts[1].orders, 2);
      // The weeks before the last seven days are not in the trend.
      expect(analytics.trend.fold<double>(0, (sum, d) => sum + d.quantity), 6);
    });

    test('keeps only the six best', () {
      final analytics = ProductionAnalytics.fromRows([
        for (var i = 1; i <= 9; i++)
          _order(i, 'P$i', i.toDouble(), DateTime(2026, 10, 14, 10)),
      ], now: _now);

      expect(analytics.topProducts, hasLength(6));
      expect(analytics.topProducts.first.name, 'P9');
      expect(analytics.topProducts.last.name, 'P4');
    });

    test('leaves out rows it cannot read instead of guessing', () {
      final analytics = ProductionAnalytics.fromRows([
        {
          'product_id': false,
          'qty_produced': 4,
          'date_finished': '2026-10-16 08:00:00',
        },
        {
          'product_id': [1, 'Table'],
          'qty_produced': 4,
          'date_finished': false,
        },
        {
          'product_id': [1, 'Table'],
          'qty_produced': 4,
          'date_finished': 'soon',
        },
      ], now: _now);

      expect(analytics.isEmpty, isTrue);
      expect(analytics.topProducts, isEmpty);
    });

    test('nothing finished is empty', () {
      expect(ProductionAnalytics.fromRows([], now: _now).isEmpty, isTrue);
    });
  });

  group('DashboardService.analytics', () {
    test(
      'reads the finished orders of the last 30 days in one request',
      () async {
        final odoo = _server(() => []);
        final service = DashboardService(
          call: odoo.call,
          ensureOnline: () async {},
          now: () => _now,
        );

        await service.analytics();

        final calls = odoo.callsTo('mrp.production.search_read');
        expect(calls, hasLength(1));
        final domain = (calls.first['args'] as List).first as List;
        expect(domain.first, ['state', '=', 'done']);
        final since =
            domain.firstWhere(
                  (term) => term is List && term.first == 'date_finished',
                )
                as List;
        expect(since[1], '>=');
        // Local midnight 29 days back, as the UTC time it is.
        final expected = DateTime(2026, 9, 17).toUtc();
        expect(
          since[2],
          startsWith(
            '${expected.year}-${expected.month.toString().padLeft(2, '0')}-'
            '${expected.day.toString().padLeft(2, '0')}',
          ),
        );
        final kwargs = Map<String, dynamic>.from(calls.first['kwargs'] as Map);
        expect(kwargs['fields'], containsAll(['product_id', 'qty_produced']));
      },
    );
  });

  group('DashboardBloc analytics', () {
    test('loads with the numbers and the work centers', () async {
      final odoo = _server(
        () => [_order(1, 'Table', 5, DateTime(2026, 10, 16, 8))],
      );
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      final done = await _settled(bloc);

      expect(done.analytics.loading, isFalse);
      expect(done.analytics.analytics?.topProducts.single.name, 'Table');
    });

    test('a refusal hides neither the numbers nor the work centers', () async {
      final odoo = _server(() => []);
      odoo.on('mrp.production.search_read', (_) => throw StateError('refused'));
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      final done = await _settled(bloc);

      expect(done.analytics.isFailed, isTrue);
      expect(
        done.valueOf(DashboardMetric.openOrders),
        const MetricValue.loaded(3),
      );
      expect(done.workCenters.hasCenters, isTrue);
    });

    test(
      'what was done in the app shows when the dashboard asks again',
      () async {
        var orders = <Map<String, dynamic>>[];
        final odoo = _server(() => orders);
        final bloc = _bloc(odoo);
        addTearDown(bloc.close);

        bloc.add(const DashboardStarted());
        final first = await _settled(bloc);
        expect(first.analytics.analytics?.isEmpty, isTrue);

        // An order is finished elsewhere in the app; the dashboard comes back
        // into view and renews quietly.
        orders = [_order(1, 'Table', 9, DateTime(2026, 10, 16, 8))];
        final states = <DashboardState>[];
        final sub = bloc.stream.listen(states.add);
        bloc.add(const DashboardRefreshed(silent: true));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await sub.cancel();

        expect(bloc.state.analytics.analytics?.trend.last.quantity, 9);
        // Quietly: the charts are never put back to loading.
        expect(states.any((state) => state.analytics.loading), isFalse);
      },
    );

    test('a failed refresh keeps the charts it had', () async {
      final odoo = _server(
        () => [_order(1, 'Table', 5, DateTime(2026, 10, 16, 8))],
      );
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      bloc.add(const DashboardStarted());
      await _settled(bloc);

      odoo.on('mrp.production.search_read', (_) => throw StateError('offline'));
      bloc.add(const DashboardRefreshed(silent: true));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(bloc.state.analytics.analytics?.topProducts, isNotEmpty);
      expect(bloc.state.analytics.error, isNotNull);
      expect(bloc.state.analytics.isFailed, isFalse);
    });

    test('retry asks for the charts only', () async {
      final odoo = _server(() => []);
      odoo.on('mrp.production.search_read', (_) => throw StateError('refused'));
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      bloc.add(const DashboardStarted());
      await _settled(bloc);
      final counts = odoo.callsTo('mrp.production.search_count').length;

      odoo.on('mrp.production.search_read', (_) => <Map<String, dynamic>>[]);
      bloc.add(const DashboardAnalyticsRetried());
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(bloc.state.analytics.analytics, isNotNull);
      expect(odoo.callsTo('mrp.production.search_count'), hasLength(counts));
    });
  });

  group('DashboardAnalytics widget', () {
    final days = [
      for (var i = 0; i < 7; i++)
        DailyProduction(
          day: DateTime(2026, 10, 10 + i),
          quantity: i == 2 ? 17 : 0,
          orders: i == 2 ? 3 : 0,
        ),
    ];

    Widget app(Widget child, {ThemeMode mode = ThemeMode.light}) => MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      darkTheme: ThemeData.dark().copyWith(
        splashFactory: NoSplash.splashFactory,
      ),
      themeMode: mode,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

    testWidgets('draws both charts', (tester) async {
      usePhoneScreen(tester, height: 1400);
      await tester.pumpWidget(
        app(
          DashboardAnalytics(
            board: AnalyticsBoard(
              analytics: ProductionAnalytics(
                trend: days,
                topProducts: const [
                  ProductProduction(
                    id: 1,
                    name: '[FURN_8855] Table',
                    quantity: 48,
                    orders: 4,
                  ),
                ],
              ),
            ),
            onRetry: () {},
          ),
        ),
      );
      await settle(tester);

      expect(find.text('Production Trend'), findsOneWidget);
      expect(find.text('Top Products'), findsOneWidget);
      expect(find.text('Tap bars for details'), findsOneWidget);
      expect(find.byType(LineChart), findsOneWidget);
      expect(find.byType(BarChart), findsOneWidget);
      expect(find.text('Oct 12'), findsOneWidget);
      // The code is not in the way under the bar.
      expect(find.text('Table'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('says so when nothing was produced', (tester) async {
      usePhoneScreen(tester, height: 1400);
      await tester.pumpWidget(
        app(
          DashboardAnalytics(
            board: const AnalyticsBoard(analytics: ProductionAnalytics()),
            onRetry: () {},
          ),
        ),
      );
      await settle(tester);

      expect(find.byType(LineChart), findsNothing);
      expect(find.byType(BarChart), findsNothing);
      expect(find.text('Nothing produced in the last 7 days'), findsOneWidget);
      expect(
        find.text('No products produced in the last 30 days'),
        findsOneWidget,
      );
    });

    testWidgets('a failure offers a retry', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        app(
          DashboardAnalytics(
            board: const AnalyticsBoard(error: 'boom'),
            onRetry: () => retried++,
          ),
        ),
      );

      expect(find.text('The charts could not be loaded.'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      expect(retried, 1);
    });

    testWidgets('draws in the dark theme too', (tester) async {
      usePhoneScreen(tester, height: 1400);
      await tester.pumpWidget(
        app(
          mode: ThemeMode.dark,
          DashboardAnalytics(
            board: AnalyticsBoard(
              analytics: ProductionAnalytics(
                trend: days,
                topProducts: const [
                  ProductProduction(id: 1, name: 'Table', quantity: 3),
                ],
              ),
            ),
            onRetry: () {},
          ),
        ),
      );
      await settle(tester);

      expect(find.byType(LineChart), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
