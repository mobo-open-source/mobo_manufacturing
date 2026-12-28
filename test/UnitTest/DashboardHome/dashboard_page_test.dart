import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_state_view.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_bloc.dart';
import 'package:mobo_manufacturing_app/core/navigation/global_keys.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/DashboardHome/pages/dashboard_page.dart';
import 'package:mobo_manufacturing_app/DashboardHome/service/dashboard_service.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_work_centers.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_greeting.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';
import 'package:mobo_manufacturing_app/shared/widgets/skeleton.dart';
import 'package:shimmer/shimmer.dart';

import '../BoM/bom_fixtures.dart';
import '../BoM/bom_harness.dart';

final _morning = DateTime(2026, 10, 15, 9, 0);

Map<String, dynamic> _center(
  int id,
  String name, {
  String state = 'normal',
  int count = 0,
  int ready = 0,
  int progress = 0,
  int late = 0,
  double oee = 0,
}) => {
  'id': id,
  'name': name,
  'working_state': state,
  'workorder_count': count,
  'workorder_ready_count': ready,
  'workorder_progress_count': progress,
  'workorder_late_count': late,
  'oee': oee,
  'oee_target': 90.0,
};

FakeOdoo _server() {
  final odoo = FakeOdoo();
  odoo.on('mrp.workcenter.fields_get', (_) => <String, dynamic>{});
  for (final model in ['mrp.production']) {
    odoo.on('$model.search_count', (_) => 7);
  }
  odoo.on('mrp.production.search_read', (_) => <Map<String, dynamic>>[]);
  odoo.on(
    'mrp.workcenter.search_read',
    (_) => [
      _center(
        1,
        'Bench',
        state: 'done',
        count: 5,
        ready: 3,
        progress: 1,
        late: 1,
        oee: 80,
      ),
      _center(2, 'Paint'),
    ],
  );
  return odoo;
}

DashboardBloc _bloc(FakeOdoo odoo) => DashboardBloc(
  DashboardService(
    call: odoo.call,
    ensureOnline: () async {},
    now: () => _morning,
  ),
  clock: () => _morning,
);

Widget _app(
  DashboardBloc bloc, {
  ValueChanged<DashboardLink>? onOpen,
  String? userName = 'Ana Silva',
  Widget? userAvatar,
  bool userLoading = false,
  DateTime Function()? clock,
  ThemeMode themeMode = ThemeMode.light,
}) => MaterialApp(
  // As in the app: the observer tells the dashboard when a screen opened over
  // it closes.
  navigatorObservers: [routeObserver],
  theme: ThemeData(splashFactory: NoSplash.splashFactory),
  darkTheme: ThemeData.dark().copyWith(splashFactory: NoSplash.splashFactory),
  themeMode: themeMode,
  home: Scaffold(
    body: BlocProvider.value(
      value: bloc,
      child: DashboardPage(
        userName: userName,
        userAvatar: userAvatar,
        userLoading: userLoading,
        onOpen: onOpen ?? (_) {},
        clock: clock ?? () => _morning,
      ),
    ),
  ),
);

/// A tall phone, so the whole dashboard is laid out at once.
void _tallPhone(WidgetTester tester) => usePhoneScreen(tester, height: 12000);

void main() {
  testWidgets('loads on opening and shows every section', (tester) async {
    _tallPhone(tester);
    final odoo = _server();
    final bloc = _bloc(odoo);
    addTearDown(bloc.close);

    await tester.pumpWidget(_app(bloc));
    await settle(tester);

    for (final section in DashboardSection.values) {
      expect(find.text(section.title), findsOneWidget);
    }
    for (final metric in DashboardMetric.values) {
      expect(
        find.text(metric.title),
        findsWidgets,
        reason: '${metric.name} has a card',
      );
    }
    expect(find.text('7'), findsWidgets);
    expect(find.text('Good Morning Ana!'), findsOneWidget);
    expect(
      find.text('Manage Your Manufacturing Operations Efficiently'),
      findsOneWidget,
    );
    expect(find.text('Bench'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('while loading it is solid blocks, never bars or lines', (
    tester,
  ) async {
    _tallPhone(tester);
    final odoo = _server();
    final slow = Completer<int>();
    for (final model in ['mrp.production']) {
      odoo.on('$model.search_count', (_) => slow.future);
    }
    final chart = Completer<List<Map<String, dynamic>>>();
    odoo.on('mrp.workcenter.search_read', (_) => chart.future);
    final production = Completer<List<Map<String, dynamic>>>();
    odoo.on('mrp.production.search_read', (_) => production.future);
    final bloc = _bloc(odoo);
    addTearDown(bloc.close);

    await tester.pumpWidget(_app(bloc));
    await settle(tester);

    // Every card, the work centers section and the two charts are one block
    // each.
    expect(
      find.byType(SkeletonCard),
      findsNWidgets(DashboardMetric.values.length + 4),
    );
    expect(find.byType(SkeletonBar), findsNothing);
    expect(find.byType(SkeletonCircle), findsNothing);
    // The greeting does not wait for the numbers.
    expect(find.text('Good Morning Ana!'), findsOneWidget);

    slow.complete(4);
    chart.complete([]);
    production.complete([]);
    await settle(tester);

    expect(find.byType(SkeletonCard), findsNothing);
    expect(find.text('4'), findsWidgets);
  });

  testWidgets(
    'reads top to bottom: greeting, manufacturing orders, work centers',
    (tester) async {
      _tallPhone(tester);
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc));
      await settle(tester);

      double top(Finder finder) => tester.getTopLeft(finder).dy;
      final greeting = top(find.text('Good Morning Ana!'));
      final orders = top(find.text('Manufacturing Orders'));
      final centers = top(find.text('Work Centers'));

      expect(greeting, lessThan(orders));
      expect(orders, lessThan(centers));
      // The cards of each section sit under their own heading.
      expect(top(find.text('Open Orders')), greaterThan(orders));
      expect(top(find.text('Open Orders')), lessThan(centers));
      expect(top(find.text('Bench')), greaterThan(centers));
    },
  );

  group('tap-through', () {
    testWidgets('a card opens its list, filtered as it counted', (
      tester,
    ) async {
      _tallPhone(tester);
      final opened = <DashboardLink>[];
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, onOpen: opened.add));
      await settle(tester);

      await tester.tap(find.text('Delayed Orders'));
      await tester.tap(find.text('To Close'));

      expect(opened, [
        DashboardMetric.delayedOrders.link,
        DashboardMetric.toCloseOrders.link,
      ]);
      expect(opened[0].tab, DashboardTab.manufacturingOrders);
      expect(opened[0].filters, ['delays']);
      expect(opened[1].tab, DashboardTab.manufacturingOrders);
      expect(opened[1].filters, ['close']);
    });

    testWidgets('a work center button opens its work orders', (tester) async {
      _tallPhone(tester);
      final opened = <DashboardLink>[];
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, onOpen: opened.add));
      await settle(tester);

      await tester.tap(find.text('Work Orders'));

      expect(opened.single.tab, DashboardTab.workOrders);
      expect(opened.single.workCenterId, 1);
      expect(opened.single.filters, ['ready', 'progress']);
    });

    testWidgets('a count on a work center opens just those work orders', (
      tester,
    ) async {
      _tallPhone(tester);
      final opened = <DashboardLink>[];
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, onOpen: opened.add));
      await settle(tester);

      await tester.tap(find.text('Late'));

      expect(
        opened.single,
        const DashboardLink(
          DashboardTab.workOrders,
          filters: ['late'],
          workCenterId: 1,
        ),
      );
    });

    testWidgets('an idle work center offers to plan orders', (tester) async {
      _tallPhone(tester);
      final opened = <DashboardLink>[];
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, onOpen: opened.add));
      await settle(tester);

      await tester.tap(find.text('Plan Orders'));

      expect(opened.single.tab, DashboardTab.workOrders);
    });
  });

  group('when something fails', () {
    testWidgets('one failing card says so, and a tap asks again', (
      tester,
    ) async {
      _tallPhone(tester);
      final odoo = _server();
      var broken = true;
      odoo.on('mrp.production.search_count', (payload) {
        final delays = '${(payload['args'] as List).first}'.contains(
          'delay_alert_date',
        );
        if (delays && broken) throw StateError('no access');
        return delays ? 11 : 7;
      });
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc));
      await settle(tester);

      // The other cards are not held back.
      expect(find.text('Open Orders'), findsWidgets);
      expect(find.text('Could not load. Tap to retry.'), findsOneWidget);
      expect(find.byType(BomStateView), findsNothing);

      broken = false;
      await tester.tap(find.text('Delayed Orders'));
      await settle(tester);

      expect(find.text('Could not load. Tap to retry.'), findsNothing);
      expect(find.text('11'), findsOneWidget);
    });

    testWidgets('everything failing is one centered message, not a scroll', (
      tester,
    ) async {
      _tallPhone(tester);
      final odoo = _server();
      var offline = true;
      final online = _server();
      // Every request fails until the signal is back.
      for (final model in ['mrp.production']) {
        odoo.on('$model.search_count', (payload) {
          if (offline) throw NoInternetException('No internet connection.');
          return online.call(payload);
        });
      }
      odoo.on('mrp.workcenter.search_read', (payload) {
        if (offline) throw NoInternetException('No internet connection.');
        return online.call(payload);
      });
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc));
      await settle(tester);

      expect(find.text('Could not load the dashboard'), findsOneWidget);
      expect(find.textContaining('No internet connection'), findsOneWidget);
      expect(find.byType(ListView), findsNothing);
      expect(find.byType(DashboardPage), findsOneWidget);

      offline = false;
      await tester.tap(find.text('Retry'));
      await settle(tester);

      expect(find.text('Could not load the dashboard'), findsNothing);
      expect(find.text('Open Orders'), findsOneWidget);
    });

    testWidgets('failed work centers can be asked for again', (tester) async {
      _tallPhone(tester);
      final odoo = _server();
      var broken = true;
      odoo.on('mrp.workcenter.search_read', (_) {
        if (broken) throw StateError('x');
        return [_center(5, 'Weld')];
      });
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc));
      await settle(tester);
      expect(
        find.text('The work centers could not be loaded.'),
        findsOneWidget,
      );

      broken = false;
      await tester.tap(
        find.descendant(
          of: find.byType(DashboardWorkCenters),
          matching: find.text('Retry'),
        ),
      );
      await settle(tester);

      expect(find.text('Weld'), findsOneWidget);
    });
  });

  group('refreshing', () {
    testWidgets(
      'pulling down shows every card as a solid block until the answers come',
      (tester) async {
        _tallPhone(tester);
        final odoo = _server();
        final bloc = _bloc(odoo);
        addTearDown(bloc.close);

        await tester.pumpWidget(_app(bloc));
        await settle(tester);
        expect(find.byType(SkeletonCard), findsNothing);

        final slow = Completer<int>();
        for (final model in ['mrp.production']) {
          odoo.on('$model.search_count', (_) => slow.future);
        }
        final chart = Completer<List<Map<String, dynamic>>>();
        odoo.on('mrp.workcenter.search_read', (_) => chart.future);

        await tester.fling(find.byType(ListView), const Offset(0, 1600), 1000);
        await settle(tester, frames: 40);

        // Every card and every work center are blocks, with nothing drawn on them.
        expect(
          find.byType(SkeletonCard),
          findsNWidgets(DashboardMetric.values.length + 2),
        );
        expect(find.byType(SkeletonBar), findsNothing);
        // The greeting is the user's, not the numbers': it stays.
        expect(find.text('Good Morning Ana!'), findsOneWidget);

        slow.complete(5);
        chart.complete([]);
        await settle(tester, frames: 40);

        expect(find.byType(SkeletonCard), findsNothing);
        expect(find.text('5'), findsWidgets);
      },
    );

    testWidgets('pulling down asks again', (tester) async {
      _tallPhone(tester);
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc));
      await settle(tester);
      final loaded = odoo.callsTo('mrp.production.search_count').length;
      // One request per manufacturing order card.
      expect(
        loaded,
        DashboardMetric.values
            .where((m) => m.link.tab == DashboardTab.manufacturingOrders)
            .length,
      );

      odoo.on('mrp.production.search_count', (_) => 9);
      await tester.fling(find.byType(ListView), const Offset(0, 1600), 1000);
      await settle(tester, frames: 40);

      expect(
        odoo.callsTo('mrp.production.search_count'),
        hasLength(loaded * 2),
      );
      expect(find.text('9'), findsWidgets);
    });

    testWidgets(
      'with no signal the old numbers stay, and the greeting says it is offline',
      (tester) async {
        _tallPhone(tester);
        final odoo = _server();
        final bloc = _bloc(odoo);
        addTearDown(bloc.close);

        await tester.pumpWidget(_app(bloc));
        await settle(tester);
        expect(
          find.text('Manage Your Manufacturing Operations Efficiently'),
          findsOneWidget,
        );

        for (final model in ['mrp.production']) {
          odoo.on(
            '$model.search_count',
            (_) => throw NoInternetException('No internet connection.'),
          );
        }
        await tester.fling(find.byType(ListView), const Offset(0, 1600), 1000);
        await settle(tester, frames: 40);

        expect(
          find.text('Working offline - some features may be limited'),
          findsOneWidget,
        );
        // Still the numbers it had, not a screen of dashes.
        expect(find.text('7'), findsWidgets);
        expect(find.text('–'), findsNothing);
        expect(find.byType(BomStateView), findsNothing);
      },
    );

    testWidgets('coming back to the tab always renews the numbers', (
      tester,
    ) async {
      _tallPhone(tester);
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc));
      await settle(tester);
      final first = odoo.calls.length;

      // Away from the tab and straight back — not "old" by any clock, yet
      // something may have been done meanwhile.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(bloc));
      await settle(tester, frames: 20);

      expect(odoo.calls.length, greaterThan(first));
    });

    testWidgets('what was done while away is counted when coming back', (
      tester,
    ) async {
      _tallPhone(tester);
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      await tester.pumpWidget(_app(bloc));
      await settle(tester);
      expect(find.text('7'), findsWidgets);

      // A manufacturing order is created on another tab.
      odoo.on('mrp.production.search_count', (_) => 8);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(bloc));
      await tester.pump();
      // The old numbers stay in place until the new ones arrive: no flash.
      expect(find.byType(SkeletonCard), findsNothing);
      await settle(tester, frames: 20);

      expect(find.text('8'), findsWidgets);
      expect(find.byType(SkeletonCard), findsNothing);
    });

    testWidgets('closing a screen opened over it renews them too', (
      tester,
    ) async {
      _tallPhone(tester);
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      await tester.pumpWidget(_app(bloc));
      await settle(tester);

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('a screen over it')),
        ),
      );
      await settle(tester, frames: 14);
      expect(find.text('a screen over it'), findsOneWidget);
      final before = odoo.calls.length;

      // Something is edited there, then the screen closes.
      odoo.on('mrp.production.search_count', (_) => 12);
      navigator.pop();
      await settle(tester, frames: 20);

      expect(odoo.calls.length, greaterThan(before));
      expect(find.text('12'), findsWidgets);
      expect(find.byType(SkeletonCard), findsNothing);
    });

    testWidgets(
      'opening a screen over it does not renew, only closing it does',
      (tester) async {
        _tallPhone(tester);
        final odoo = _server();
        final bloc = _bloc(odoo);
        addTearDown(bloc.close);
        await tester.pumpWidget(_app(bloc));
        await settle(tester);
        final before = odoo.calls.length;

        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('over')),
              ),
            );
        await settle(tester, frames: 14);

        expect(odoo.calls.length, before);
      },
    );

    testWidgets('coming back never shows a skeleton over numbers it has', (
      tester,
    ) async {
      _tallPhone(tester);
      final odoo = _server();
      final bloc = _bloc(odoo);
      addTearDown(bloc.close);
      await tester.pumpWidget(_app(bloc));
      await settle(tester);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(bloc, clock: () => _morning.add(const Duration(minutes: 5))),
      );
      await tester.pump();

      expect(find.byType(SkeletonCard), findsNothing);
      expect(find.text('Open Orders'), findsOneWidget);
    });
  });

  group('the greeting on the page', () {
    testWidgets('takes the name when the profile arrives', (tester) async {
      _tallPhone(tester);
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, userName: 'Unknown'));
      await settle(tester);
      expect(find.text('Good Morning!'), findsOneWidget);
      expect(find.textContaining('Unknown'), findsNothing);

      await tester.pumpWidget(_app(bloc, userName: 'Priya Nair'));
      await settle(tester);

      expect(find.text('Good Morning Priya!'), findsOneWidget);
    });

    testWidgets('waits for the user, one solid block, then shows them', (
      tester,
    ) async {
      _tallPhone(tester);
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, userLoading: true));
      await settle(tester);
      expect(find.textContaining('Good Morning'), findsNothing);
      expect(find.byType(Shimmer), findsOneWidget);
      // The numbers below are not held back by it.
      expect(find.text('Open Orders'), findsOneWidget);

      await tester.pumpWidget(_app(bloc));
      await settle(tester);
      expect(find.text('Good Morning Ana!'), findsOneWidget);
      expect(find.byType(Shimmer), findsNothing);
    });

    testWidgets('shows the picture it is given', (tester) async {
      _tallPhone(tester);
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, userAvatar: const Text('PIC')));
      await settle(tester);

      expect(find.text('PIC'), findsOneWidget);
    });

    testWidgets('follows the time of day', (tester) async {
      _tallPhone(tester);
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(
        _app(bloc, clock: () => DateTime(2026, 10, 15, 18)),
      );
      await settle(tester);

      expect(find.text('Good Evening Ana!'), findsOneWidget);
    });
  });

  group('layout', () {
    testWidgets('holds on a narrow phone with large text', (tester) async {
      tester.view.physicalSize = const Size(960, 12000); // 320 wide
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, userName: 'Bartholomew Fitzgerald'));
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(DashboardGreetingCard), findsOneWidget);
    });

    testWidgets('draws in the dark theme', (tester) async {
      _tallPhone(tester);
      final bloc = _bloc(_server());
      addTearDown(bloc.close);

      await tester.pumpWidget(_app(bloc, themeMode: ThemeMode.dark));
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Open Orders'), findsOneWidget);
    });
  });
}
