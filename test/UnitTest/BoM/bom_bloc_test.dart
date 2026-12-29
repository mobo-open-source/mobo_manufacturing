import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_bloc.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_event.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_state.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';

import 'bom_fixtures.dart';

Map<String, dynamic> row(
  int id,
  String product, {
  String type = 'normal',
  String unit = 'Units',
  int? template,
}) => {
  'id': id,
  'code': 'B-$id',
  'product_tmpl_id': [template ?? id * 10, product],
  'product_id': false,
  'type': type,
  'product_qty': 1.0,
  'product_uom_id': [1, unit],
  'company_id': [1, 'My Company'],
  'active': true,
  'sequence': 1,
  'bom_line_ids': [],
  'byproduct_ids': [],
  'operation_ids': [],
};

void main() {
  late FakeOdoo odoo;
  late BomService service;
  var rows = <Map<String, dynamic>>[];

  setUp(() {
    BomService.clearCache();
    odoo = FakeOdoo();
    installSchema(odoo, OdooVersion.v18);
    rows = [row(1, 'Table'), row(2, 'Chair')];
    odoo.on('mrp.bom.search_read', (_) => rows);
    odoo.on('mrp.bom.search_count', (_) => rows.length);
    service = serviceFor(odoo, server: 'bloc-${DateTime.now().microsecond}');
  });

  BomBloc build() => BomBloc(service);

  group('loading', () {
    blocTest<BomBloc, BomState>(
      'first load shows the skeleton, then the rows',
      build: build,
      act: (bloc) => bloc.add(const BomStarted()),
      expect: () => [
        isA<BomLoading>(),
        isA<BomLoaded>()
            .having((s) => s.items.map((i) => i.title), 'titles', [
              'Table',
              'Chair',
            ])
            .having((s) => s.total, 'total', 2),
      ],
    );

    blocTest<BomBloc, BomState>(
      'a failed load says why, in words',
      build: build,
      setUp: () =>
          odoo.on('mrp.bom.search_read', (_) => throw TimeoutException('slow')),
      act: (bloc) => bloc.add(const BomStarted()),
      expect: () => [
        isA<BomLoading>(),
        isA<BomFailure>().having(
          (s) => s.message,
          'message',
          'The server took too long to answer. Please try again.',
        ),
      ],
    );

    blocTest<BomBloc, BomState>(
      'offline is reported as offline',
      build: () => BomBloc(
        serviceFor(
          odoo,
          server: 'offline',
          ensureOnline: () async => throw NoInternetException('x'),
        ),
      ),
      act: (bloc) => bloc.add(const BomStarted()),
      expect: () => [
        isA<BomLoading>(),
        isA<BomFailure>().having(
          (s) => s.message,
          'message',
          'No internet connection. Please check your network and try again.',
        ),
      ],
      verify: (_) => expect(odoo.calls, isEmpty),
    );

    blocTest<BomBloc, BomState>(
      'retry loads the same query again after a failure',
      build: build,
      setUp: () {
        var failing = true;
        odoo.on('mrp.bom.search_read', (_) {
          if (failing) {
            failing = false;
            throw TimeoutException('slow');
          }
          return rows;
        });
      },
      act: (bloc) async {
        bloc.add(const BomSearchChanged('tab'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        bloc.add(const BomRetried());
      },
      expect: () => [
        isA<BomLoading>(),
        isA<BomFailure>().having((s) => s.query.search, 'search', 'tab'),
        isA<BomLoading>().having((s) => s.query.search, 'search', 'tab'),
        isA<BomLoaded>().having((s) => s.query.search, 'search', 'tab'),
      ],
    );
  });

  group('search, filters and paging', () {
    blocTest<BomBloc, BomState>(
      'a search goes back to page 0 and keeps the header\'s counts meanwhile',
      build: build,
      act: (bloc) async {
        bloc.add(const BomStarted());
        await Future<void>.delayed(const Duration(milliseconds: 20));
        bloc.add(const BomPageRequested(1));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        bloc.add(const BomSearchChanged('chair'));
      },
      expect: () => [
        isA<BomLoading>(),
        isA<BomLoaded>(),
        isA<BomLoading>()
            .having((s) => s.query.page, 'page', 1)
            .having((s) => s.previous?.total, 'previous total', 2),
        isA<BomLoaded>().having((s) => s.query.page, 'page', 1),
        isA<BomLoading>()
            .having((s) => s.query.page, 'page', 0)
            .having((s) => s.query.search, 'search', 'chair'),
        isA<BomLoaded>(),
      ],
      verify: (_) {
        final domain = odoo.callsTo('mrp.bom.search_read').last['args'] as List;
        expect(domain.first, contains('|'));
        final kwargs =
            odoo.callsTo('mrp.bom.search_read').last['kwargs'] as Map;
        expect(kwargs['offset'], 0);
      },
    );

    blocTest<BomBloc, BomState>(
      'filters and grouping reach the server',
      build: build,
      act: (bloc) => bloc.add(
        const BomFiltersApplied(
          types: ['phantom'],
          archivedOnly: true,
          groupBy: 'type',
        ),
      ),
      expect: () => [
        isA<BomLoading>(),
        isA<BomLoaded>()
            .having((s) => s.query.hasFilters, 'hasFilters', isTrue)
            .having((s) => s.query.filterKeys, 'keys', ['phantom', 'archived']),
      ],
      verify: (_) {
        final call = odoo.callTo('mrp.bom.search_read');
        expect((call['args'] as List).first, [
          [
            'type',
            'in',
            ['phantom'],
          ],
          ['active', '=', false],
        ]);
        expect((call['kwargs'] as Map)['order'], 'type, sequence, id');
      },
    );

    blocTest<BomBloc, BomState>(
      'a type filter reaches the server and counts as a filter',
      build: build,
      act: (bloc) => bloc.add(const BomFiltersApplied(types: ['phantom'])),
      expect: () => [
        isA<BomLoading>(),
        isA<BomLoaded>()
            .having((s) => s.query.hasFilters, 'hasFilters', isTrue)
            .having((s) => s.query.filterKeys, 'keys', ['phantom']),
      ],
      verify: (_) {
        final call = odoo.callTo('mrp.bom.search_read');
        expect((call['args'] as List).first, [
          [
            'type',
            'in',
            ['phantom'],
          ],
        ]);
        // The count behind the pager uses the same domain.
        expect(
          odoo.argsOf('mrp.bom.search_count'),
          odoo.argsOf('mrp.bom.search_read'),
        );
      },
    );

    blocTest<BomBloc, BomState>(
      'clearing the filters keeps the search',
      build: build,
      act: (bloc) async {
        bloc.add(const BomSearchChanged('tab'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        bloc.add(
          const BomFiltersApplied(types: ['normal'], groupBy: 'product'),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        bloc.add(const BomFiltersCleared());
      },
      verify: (bloc) {
        final query = bloc.state.query;
        expect(query.search, 'tab');
        expect(query.hasFilters, isFalse);
        expect(query.groupBy, isNull);
      },
    );
  });

  group('refresh', () {
    blocTest<BomBloc, BomState>(
      'refreshes behind the rows without flashing the skeleton',
      build: build,
      seed: () => BomLoaded(query: const BomQuery(), items: const [], total: 0),
      act: (bloc) => bloc.add(const BomRefreshed()),
      expect: () => [
        isA<BomLoaded>().having((s) => s.items.length, 'items', 2),
      ],
    );

    blocTest<BomBloc, BomState>(
      'a failed refresh keeps the rows and says why',
      build: build,
      setUp: () =>
          odoo.on('mrp.bom.search_read', (_) => throw TimeoutException('slow')),
      seed: () => BomLoaded(query: const BomQuery(), items: [], total: 0),
      act: (bloc) => bloc.add(const BomRefreshed()),
      expect: () => [
        isA<BomLoaded>()
            .having((s) => s.refreshError, 'refreshError', isNotNull)
            .having((s) => s.refreshFailures, 'failures', 1),
      ],
    );

    // A refresh that returns the same rows emits an equal state, which a bloc
    // swallows — so a RefreshIndicator cannot wait on the state stream.
    test('the completer finishes even when the state did not change', () async {
      final bloc = build();
      bloc.add(const BomStarted());
      await bloc.stream.firstWhere((s) => s is BomLoaded);

      final done = Completer<void>();
      bloc.add(BomRefreshed(done: done));

      await done.future.timeout(const Duration(seconds: 2));
      await bloc.close();
    });

    test('the completer finishes when the refresh fails', () async {
      final bloc = build();
      bloc.add(const BomStarted());
      await bloc.stream.firstWhere((s) => s is BomLoaded);
      odoo.on('mrp.bom.search_read', (_) => throw TimeoutException('slow'));

      final done = Completer<void>();
      bloc.add(BomRefreshed(done: done));

      await done.future.timeout(const Duration(seconds: 2));
      expect((bloc.state as BomLoaded).refreshError, isNotNull);
      await bloc.close();
    });
  });

  group('stale answers', () {
    // Typing fires a request per pause and answers do not always come back in
    // order: a slow answer for "ab" must not replace the answer for "abc".
    test('a slow earlier request does not overwrite a newer one', () async {
      final slow = Completer<List<Map<String, dynamic>>>();
      odoo.on('mrp.bom.search_read', (payload) {
        final domain = (payload['args'] as List).first as List;
        return domain.isEmpty ? slow.future : [row(9, 'Newer')];
      });
      final bloc = build();

      bloc.add(const BomStarted()); // slow: answers last
      await Future<void>.delayed(const Duration(milliseconds: 20));
      bloc.add(const BomSearchChanged('new')); // fast: answers first
      await bloc.stream.firstWhere(
        (s) => s is BomLoaded && s.items.first.title == 'Newer',
      );

      slow.complete([row(1, 'Older')]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect((bloc.state as BomLoaded).items.single.title, 'Newer');
      await bloc.close();
    });

    // The bloc outlives an account switch; the previous user's answer must
    // not land on the new user's screen.
    test('an answer that arrives after a reset is dropped', () async {
      final slow = Completer<List<Map<String, dynamic>>>();
      odoo.on('mrp.bom.search_read', (_) => slow.future);
      final bloc = build();

      bloc.add(const BomStarted());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      bloc.add(const BomReset());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      slow.complete([row(1, 'Previous user\'s BoM')]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(bloc.state, isA<BomInitial>());
      await bloc.close();
    });
  });

  group('account and company changes', () {
    blocTest<BomBloc, BomState>(
      'reset drops everything',
      build: build,
      seed: () => BomLoaded(query: const BomQuery(), items: const [], total: 0),
      act: (bloc) => bloc.add(const BomReset()),
      expect: () => [isA<BomInitial>()],
    );

    // A tab nobody opened costs no request on a company switch.
    blocTest<BomBloc, BomState>(
      'reloading an unopened list does nothing',
      build: build,
      act: (bloc) => bloc.add(const BomReloaded()),
      expect: () => <BomState>[],
      verify: (_) => expect(odoo.calls, isEmpty),
    );

    blocTest<BomBloc, BomState>(
      'reloading an opened list starts again from page 0',
      build: build,
      seed: () => BomLoaded(
        query: const BomQuery(page: 3, search: 'tab'),
        items: const [],
        total: 200,
      ),
      act: (bloc) => bloc.add(const BomReloaded()),
      expect: () => [
        isA<BomLoading>().having((s) => s.query.page, 'page', 0),
        isA<BomLoaded>().having((s) => s.query.search, 'search', 'tab'),
      ],
    );
  });

  group('groups', () {
    blocTest<BomBloc, BomState>(
      'toggling a group collapses it without a request',
      build: build,
      seed: () => BomLoaded(
        query: const BomQuery(groupBy: 'product'),
        items: const [],
        total: 0,
      ),
      act: (bloc) {
        bloc.add(const BomGroupToggled('Table'));
        bloc.add(const BomGroupToggled('Table'));
      },
      expect: () => [
        isA<BomLoaded>().having(
          (s) => s.groupExpanded['Table'],
          'Table',
          isFalse,
        ),
        isA<BomLoaded>().having(
          (s) => s.groupExpanded['Table'],
          'Table',
          isTrue,
        ),
      ],
      verify: (_) => expect(odoo.calls, isEmpty),
    );

    test('rows are grouped by product, type or unit', () async {
      rows = [
        row(1, 'Table', template: 10),
        row(2, 'Table', type: 'phantom', unit: 'Dozens', template: 10),
        row(3, 'Chair'),
      ];
      final bloc = build();

      bloc.add(const BomFiltersApplied(groupBy: 'product'));
      var loaded =
          await bloc.stream.firstWhere((s) => s is BomLoaded) as BomLoaded;
      expect(loaded.groups.map((g) => g.name), ['Table', 'Chair']);
      expect(loaded.groups.first.items, hasLength(2));

      bloc.add(const BomFiltersApplied(groupBy: 'type'));
      loaded =
          await bloc.stream.firstWhere(
                (s) => s is BomLoaded && s.query.groupBy == 'type',
              )
              as BomLoaded;
      expect(loaded.groups.map((g) => g.name), ['Manufacture', 'Kit']);

      bloc.add(const BomFiltersApplied(groupBy: 'uom'));
      loaded =
          await bloc.stream.firstWhere(
                (s) => s is BomLoaded && s.query.groupBy == 'uom',
              )
              as BomLoaded;
      expect(loaded.groups.map((g) => g.name), ['Units', 'Dozens']);

      await bloc.close();
    });

    test('an ungrouped list has no groups', () {
      expect(
        BomLoaded(query: const BomQuery(), items: const [], total: 0).groups,
        isEmpty,
      );
    });
  });
}
