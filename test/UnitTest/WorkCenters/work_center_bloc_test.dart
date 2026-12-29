import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/WorkCenters/bloc/work_center_bloc.dart';
import 'package:mobo_manufacturing_app/WorkCenters/bloc/work_center_event.dart';
import 'package:mobo_manufacturing_app/WorkCenters/bloc/work_center_state.dart';
import 'package:mobo_manufacturing_app/WorkCenters/model/work_center_models.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';
import 'package:mobo_manufacturing_app/core/company/session/company_session_manager.dart';

import '../BoM/bom_fixtures.dart';
import 'work_center_fixtures.dart';

void main() {
  late FakeOdoo odoo;
  late WorkCenterBloc bloc;
  var rows = <Map<String, dynamic>>[];

  setUp(() {
    WorkCenterService.clearCache();
    odoo = FakeOdoo();
    installWorkCenterSchema(odoo, OdooVersion.v18);
    rows = [wcRow(1, 'Assembly', state: 'done'), wcRow(2, 'Paint')];
    odoo.on('mrp.workcenter.search_read', (_) => rows);
    odoo.on('mrp.workcenter.search_count', (_) => rows.length);
    odoo.on('mrp.workcenter.tag.read', (_) => <dynamic>[]);
    bloc = WorkCenterBloc(
      workCenterServiceFor(
        odoo,
        server: 'bloc-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    addTearDown(bloc.close);
  });

  /// The next state that is neither the one it is in nor a loading one.
  Future<WorkCenterListState> settled() =>
      bloc.stream.firstWhere((state) => state is! WorkCenterListLoading);

  Map<String, dynamic> lastRead() =>
      odoo.callsTo('mrp.workcenter.search_read').last;

  test('starts with nothing requested', () {
    expect(bloc.state, isA<WorkCenterListInitial>());
    expect(bloc.state.query, const WorkCenterQuery());
  });

  group('loading', () {
    test('shows loading, then the first page', () async {
      final states = <WorkCenterListState>[];
      bloc.stream.listen(states.add);

      bloc.add(const WorkCentersStarted());
      final loaded = await settled();

      expect(states.first, isA<WorkCenterListLoading>());
      expect(loaded, isA<WorkCenterListLoaded>());
      final page = loaded as WorkCenterListLoaded;
      expect(page.items.map((i) => i.name), ['Assembly', 'Paint']);
      expect(page.total, 2);
    });

    test('a failure is a state with words, not an exception', () async {
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => throw NoInternetException('No internet connection.'),
      );

      bloc.add(const WorkCentersStarted());
      final failed = await settled();

      expect(failed, isA<WorkCenterListFailure>());
      expect((failed as WorkCenterListFailure).message, contains('internet'));
    });

    test('retry asks again, showing the loading state', () async {
      var broken = true;
      odoo.on('mrp.workcenter.search_read', (_) {
        if (broken) throw StateError('x');
        return rows;
      });
      bloc.add(const WorkCentersStarted());
      expect(await settled(), isA<WorkCenterListFailure>());

      broken = false;
      bloc.add(const WorkCentersRetried());

      expect(await settled(), isA<WorkCenterListLoaded>());
    });
  });

  group('search, filters and paging', () {
    setUp(() async {
      bloc.add(const WorkCentersStarted());
      await settled();
    });

    test('a search starts again from the first page', () async {
      bloc.add(const WorkCentersPageRequested(2));
      await settled();
      expect(bloc.state.query.page, 2);

      bloc.add(const WorkCentersSearchChanged('pa'));
      await settled();

      expect(bloc.state.query.page, 0);
      expect(bloc.state.query.search, 'pa');
      expect((lastRead()['args'] as List).first, [
        '|',
        ['name', 'ilike', 'pa'],
        ['code', 'ilike', 'pa'],
      ]);
    });

    test('a page request keeps the search and filters', () async {
      bloc.add(const WorkCentersSearchChanged('a'));
      await settled();
      bloc.add(const WorkCentersFiltersApplied(states: ['blocked']));
      await settled();

      bloc.add(const WorkCentersPageRequested(1));
      await settled();

      expect(bloc.state.query.page, 1);
      expect(bloc.state.query.search, 'a');
      expect(bloc.state.query.states, ['blocked']);
      expect(
        lastRead()['kwargs'],
        containsPair('offset', WorkCenterService.pageSize),
      );
    });

    test('filters reach the server, with the search kept', () async {
      bloc.add(const WorkCentersSearchChanged('a'));
      await settled();

      bloc.add(
        const WorkCentersFiltersApplied(
          states: ['done'],
          tagIds: [3],
          archivedOnly: true,
          groupBy: 'state',
        ),
      );
      await settled();

      expect((lastRead()['args'] as List).first, [
        '|',
        ['name', 'ilike', 'a'],
        ['code', 'ilike', 'a'],
        [
          'working_state',
          'in',
          ['done'],
        ],
        [
          'tag_ids',
          'in',
          [3],
        ],
        ['active', '=', false],
      ]);
      expect(bloc.state.query.hasFilters, isTrue);
      expect(bloc.state.query.filterKeys, ['done', 'tag:3', 'archived']);
      expect(bloc.state.query.groupBy, 'state');
    });

    test(
      'clearing drops the filters and the grouping, not the search',
      () async {
        bloc.add(const WorkCentersSearchChanged('a'));
        await settled();
        bloc.add(
          const WorkCentersFiltersApplied(states: ['done'], groupBy: 'state'),
        );
        await settled();

        bloc.add(const WorkCentersFiltersCleared());
        await settled();

        expect(bloc.state.query.search, 'a');
        expect(bloc.state.query.hasFilters, isFalse);
        expect(bloc.state.query.groupBy, isNull);
      },
    );

    test(
      'an answer for an older question never replaces a newer one',
      () async {
        final slow = Completer<List<Map<String, dynamic>>>();
        var calls = 0;
        odoo.on('mrp.workcenter.search_read', (_) {
          calls++;
          return calls == 1 ? slow.future : [wcRow(9, 'Newer')];
        });

        bloc.add(const WorkCentersSearchChanged('ab'));
        await Future<void>.delayed(Duration.zero);
        bloc.add(const WorkCentersSearchChanged('abc'));
        final newer = await bloc.stream.firstWhere(
          (s) => s is WorkCenterListLoaded,
        );
        slow.complete([wcRow(1, 'Older')]);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect((newer as WorkCenterListLoaded).items.single.name, 'Newer');
        final now = bloc.state as WorkCenterListLoaded;
        expect(now.items.single.name, 'Newer');
        expect(now.query.search, 'abc');
      },
    );

    test('an answer for the previous account is dropped', () async {
      final slow = Completer<List<Map<String, dynamic>>>();
      odoo.on('mrp.workcenter.search_read', (_) => slow.future);

      bloc.add(const WorkCentersPageRequested(1));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await CompanySessionManager.clearSessionCache();
      slow.complete([wcRow(1, 'Old account')]);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(bloc.state, isA<WorkCenterListLoading>());
    });
  });

  group('refreshing', () {
    setUp(() async {
      bloc.add(const WorkCentersStarted());
      await settled();
    });

    test('keeps the rows on screen while asking again', () async {
      final states = <WorkCenterListState>[];
      bloc.stream.listen(states.add);
      rows = [wcRow(1, 'Assembly'), wcRow(2, 'Paint'), wcRow(3, 'Weld')];

      final done = Completer<void>();
      bloc.add(WorkCentersRefreshed(done: done));
      await done.future;
      await Future<void>.delayed(Duration.zero);

      // Never the loading state: the user is looking at these rows.
      expect(states.whereType<WorkCenterListLoading>(), isEmpty);
      expect((bloc.state as WorkCenterListLoaded).items, hasLength(3));
    });

    test('a refresh that fails keeps the rows and says why', () async {
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => throw NoInternetException('No internet connection.'),
      );

      final done = Completer<void>();
      bloc.add(WorkCentersRefreshed(done: done));
      await done.future;
      await Future<void>.delayed(Duration.zero);

      final state = bloc.state as WorkCenterListLoaded;
      expect(state.items, hasLength(2));
      expect(state.refreshError, contains('internet'));
      expect(state.refreshFailures, 1);
    });

    test('two failures are two notices, even with the same words', () async {
      odoo.on('mrp.workcenter.search_read', (_) => throw StateError('x'));

      for (var i = 0; i < 2; i++) {
        final done = Completer<void>();
        bloc.add(WorkCentersRefreshed(done: done));
        await done.future;
        await Future<void>.delayed(Duration.zero);
      }

      expect((bloc.state as WorkCenterListLoaded).refreshFailures, 2);
    });

    test('completes the waiter even when the refresh is dropped', () async {
      final done = Completer<void>();
      bloc.add(WorkCentersRefreshed(done: done));
      bloc.add(const WorkCentersSearchChanged('x'));

      await done.future.timeout(const Duration(seconds: 2));
    });
  });

  group('groups', () {
    test('by status, in the order the server returned them', () async {
      rows = [
        wcRow(1, 'A', state: 'normal'),
        wcRow(2, 'B', state: 'normal'),
        wcRow(3, 'C', state: 'blocked'),
        wcRow(4, 'D', state: 'done'),
      ];
      bloc.add(const WorkCentersFiltersApplied(groupBy: 'state'));
      final loaded = await settled() as WorkCenterListLoaded;

      expect(
        [for (final g in loaded.groups) g.name],
        ['Idle', 'Blocked', 'In Progress'],
      );
      expect(loaded.groups.first.items.map((i) => i.name), ['A', 'B']);
    });

    test('by company, with the ones that have none under None', () async {
      rows = [wcRow(1, 'A', company: 'Acme'), wcRow(2, 'B')];
      bloc.add(const WorkCentersFiltersApplied(groupBy: 'company'));
      final loaded = await settled() as WorkCenterListLoaded;

      expect([for (final g in loaded.groups) g.name], ['Acme', 'None']);
    });

    test('are empty when the list is not grouped', () async {
      bloc.add(const WorkCentersStarted());
      final loaded = await settled() as WorkCenterListLoaded;

      expect(loaded.groups, isEmpty);
    });

    test('a collapsed group stays collapsed through a refresh', () async {
      bloc.add(const WorkCentersFiltersApplied(groupBy: 'state'));
      await settled();
      bloc.add(const WorkCentersGroupToggled('Idle'));
      await Future<void>.delayed(Duration.zero);
      expect(
        (bloc.state as WorkCenterListLoaded).groupExpanded['Idle'],
        isFalse,
      );

      final done = Completer<void>();
      bloc.add(WorkCentersRefreshed(done: done));
      await done.future;
      await Future<void>.delayed(Duration.zero);

      expect(
        (bloc.state as WorkCenterListLoaded).groupExpanded['Idle'],
        isFalse,
      );

      bloc.add(const WorkCentersGroupToggled('Idle'));
      await Future<void>.delayed(Duration.zero);
      expect(
        (bloc.state as WorkCenterListLoaded).groupExpanded['Idle'],
        isTrue,
      );
    });

    test('toggling before anything is loaded does nothing', () async {
      bloc.add(const WorkCentersGroupToggled('Idle'));
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state, isA<WorkCenterListInitial>());
    });

    test('the labels of the states', () {
      expect(workCenterStateLabel(WorkCenterState.idle), 'Idle');
      expect(workCenterStateLabel(WorkCenterState.running), 'In Progress');
      expect(workCenterStateLabel(WorkCenterState.blocked), 'Blocked');
    });
  });
}
