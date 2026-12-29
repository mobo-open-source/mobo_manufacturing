import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/WorkCenters/model/work_center_models.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_payload.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';

import '../BoM/bom_fixtures.dart';
import 'work_center_fixtures.dart';

void main() {
  late FakeOdoo odoo;

  setUp(() {
    WorkCenterService.clearCache();
    odoo = FakeOdoo();
  });

  group('the schema of each version', () {
    for (final version in OdooVersion.values) {
      test('${version.name}: is read from the server, once', () async {
        installWorkCenterSchema(odoo, version);
        final service = workCenterServiceFor(
          odoo,
          server: 'schema-${version.name}',
        );

        final schema = await service.schema();
        await service.schema();

        final old = version == OdooVersion.v17 || version == OdooVersion.v18;
        expect(schema.hasDefaultCapacity, old);
        expect(schema.hasBarcode, version == OdooVersion.v20);
        expect(schema.hasLoadGraph, version != OdooVersion.v17);
        expect(schema.capacityProductRequired, old);
        expect(
          schema.capacityUom,
          version == OdooVersion.v20 ? 'uom_id' : 'product_uom_id',
        );
        expect(odoo.callsTo('mrp.workcenter.fields_get'), hasLength(1));
      });
    }

    test('lists only fields the model has', () {
      for (final version in OdooVersion.values) {
        final schema = workCenterSchemaFor(version);
        for (final field in [...schema.listFields, ...schema.detailFields]) {
          expect(
            schema.fields,
            contains(field),
            reason: '${version.name} $field',
          );
        }
        expect(
          schema.detailFields.contains('default_capacity'),
          schema.hasDefaultCapacity,
        );
        expect(schema.detailFields.contains('barcode'), schema.hasBarcode);
      }
    });

    test(
      'a server without product capacities still has work centers',
      () async {
        odoo.on(
          'mrp.workcenter.fields_get',
          (_) => workCenterFieldsFor(OdooVersion.v18),
        );
        odoo.on(
          'mrp.workcenter.capacity.fields_get',
          (_) => throw StateError('no model'),
        );

        final schema = await workCenterServiceFor(
          odoo,
          server: 'nocap',
        ).schema();

        expect(schema.hasCapacities, isFalse);
        expect(schema.capacityReadFields, isEmpty);
        expect(schema.listFields, isNotEmpty);
      },
    );

    test('a failed probe is not remembered', () async {
      var failures = 1;
      odoo.on('mrp.workcenter.fields_get', (_) {
        if (failures-- > 0) throw StateError('boom');
        return workCenterFieldsFor(OdooVersion.v19);
      });
      odoo.on(
        'mrp.workcenter.capacity.fields_get',
        (_) => capacityFieldsFor(OdooVersion.v19),
      );
      final service = workCenterServiceFor(odoo, server: 'flaky');

      await expectLater(service.schema(), throwsStateError);
      expect((await service.schema()).hasLoadGraph, isTrue);
    });

    test('each server has its own', () async {
      installWorkCenterSchema(odoo, OdooVersion.v18);
      expect(
        (await workCenterServiceFor(odoo, server: 'a').schema()).hasBarcode,
        isFalse,
      );

      installWorkCenterSchema(odoo, OdooVersion.v20);
      expect(
        (await workCenterServiceFor(odoo, server: 'b').schema()).hasBarcode,
        isTrue,
      );
    });
  });

  group('what the user may do', () {
    test('comes from the Odoo groups', () async {
      final manager = await workCenterServiceFor(
        odoo,
        multiCompany: true,
      ).capabilities();
      expect(manager.canManage, isTrue);
      expect(manager.isMultiCompany, isTrue);

      final user = await workCenterServiceFor(
        odoo,
        manager: false,
      ).capabilities();
      expect(user.canManage, isFalse);
      expect(user.isMultiCompany, isFalse);
    });
  });

  group('the list', () {
    test('the search matches the name or the code, as Odoo\'s does', () {
      expect(WorkCenterService.listDomain(search: ' bench '), [
        '|',
        ['name', 'ilike', 'bench'],
        ['code', 'ilike', 'bench'],
      ]);
      expect(WorkCenterService.listDomain(search: '   '), isEmpty);
    });

    test('states and tags are alternatives within their group', () {
      expect(
        WorkCenterService.listDomain(
          states: ['blocked', 'done'],
          tagIds: [3, 4],
        ),
        [
          [
            'working_state',
            'in',
            ['blocked', 'done'],
          ],
          [
            'tag_ids',
            'in',
            [3, 4],
          ],
        ],
      );
    });

    test('archived ones are shown only when asked for', () {
      expect(WorkCenterService.listDomain(), isEmpty);
      expect(WorkCenterService.listDomain(archivedOnly: true), [
        ['active', '=', false],
      ]);
    });

    test('grouping orders by the group, so a group is contiguous', () {
      expect(WorkCenterService.listOrder(null), 'sequence, id');
      expect(
        WorkCenterService.listOrder('state'),
        'working_state, sequence, id',
      );
      expect(
        WorkCenterService.listOrder('company'),
        'company_id, sequence, id',
      );
    });

    for (final version in OdooVersion.values) {
      test('${version.name}: a page, with the names of the tags', () async {
        installWorkCenterSchema(odoo, version);
        odoo.on(
          'mrp.workcenter.search_read',
          (_) => [
            wcRow(1, 'Assembly', tags: [3], count: 5, ready: 3),
            wcRow(2, 'Paint', tags: [3, 4]),
            'not a row',
          ],
        );
        odoo.on('mrp.workcenter.search_count', (_) => 12);
        odoo.on(
          'mrp.workcenter.tag.read',
          (_) => [
            {'id': 3, 'name': 'Heavy', 'color': 2},
            {'id': 4, 'name': 'Wet', 'color': 0},
          ],
        );
        final service = workCenterServiceFor(
          odoo,
          server: 'list-${version.name}',
        );

        final page = await service.loadWorkCenters(
          page: 2,
          search: 'a',
          states: const ['done'],
          groupBy: 'state',
        );

        expect(page.total, 12);
        expect(page.items.map((i) => i.name), ['Assembly', 'Paint']);
        expect(page.items.last.tags.map((t) => t.name), ['Heavy', 'Wet']);

        final kwargs = odoo.kwargsOf('mrp.workcenter.search_read');
        expect(kwargs['limit'], WorkCenterService.pageSize);
        expect(kwargs['offset'], 2 * WorkCenterService.pageSize);
        expect(kwargs['order'], 'working_state, sequence, id');
        // Never a field the server lacks.
        final schema = await service.schema();
        for (final field in kwargs['fields'] as List) {
          expect(schema.fields, contains(field));
        }
        // One request for every tag of the page, not one per row.
        expect(odoo.callsTo('mrp.workcenter.tag.read'), hasLength(1));
        expect(odoo.argsOf('mrp.workcenter.tag.read').first, [3, 4]);
      });
    }

    test('the count and the rows use the same domain', () async {
      installWorkCenterSchema(odoo, OdooVersion.v18);
      odoo.on('mrp.workcenter.search_read', (_) => <dynamic>[]);
      odoo.on('mrp.workcenter.search_count', (_) => 0);

      await workCenterServiceFor(
        odoo,
        server: 'dom',
      ).loadWorkCenters(search: 'x', tagIds: const [1], archivedOnly: true);

      expect(
        odoo.argsOf('mrp.workcenter.search_read').first,
        odoo.argsOf('mrp.workcenter.search_count').first,
      );
      expect(odoo.callsTo('mrp.workcenter.tag.read'), isEmpty);
    });

    test('an answer that is not a count is a total of zero', () async {
      installWorkCenterSchema(odoo, OdooVersion.v18);
      odoo.on('mrp.workcenter.search_read', (_) => <dynamic>[]);
      odoo.on('mrp.workcenter.search_count', (_) => 'oops');

      final page = await workCenterServiceFor(
        odoo,
        server: 'cnt',
      ).loadWorkCenters();
      expect(page.total, 0);
    });

    test('the tags of the filter sheet', () async {
      odoo.on(
        'mrp.workcenter.tag.search_read',
        (_) => [
          {'id': 3, 'name': 'Heavy', 'color': 2},
          {'id': 'x', 'name': 'broken'},
        ],
      );

      final tags = await workCenterServiceFor(odoo).allTags();

      expect(tags, [const WorkCenterTag(3, 'Heavy', color: 2)]);
      expect(odoo.kwargsOf('mrp.workcenter.tag.search_read')['order'], 'name');
    });
  });

  group('one work center', () {
    for (final version in OdooVersion.values) {
      test('${version.name}: is read whole', () async {
        installWorkCenter(odoo, version);
        final service = workCenterServiceFor(
          odoo,
          server: 'detail-${version.name}',
        );

        final detail = await service.loadDetail(7);

        expect(detail?.name, 'Assembly Line');
        expect(detail?.tags.map((t) => t.name), ['Heavy']);
        expect(detail?.alternatives.map((a) => a.name), ['Paint Booth']);
        expect(detail?.capacities, hasLength(1));
        expect(detail?.capacities.first.uomName, 'Units');
        expect(detail?.capacities.first.productName, 'Table');
        expect(
          detail?.defaultCapacity,
          version == OdooVersion.v17 || version == OdooVersion.v18 ? 2.0 : null,
        );

        // An archived one opens too.
        expect(odoo.argsOf('mrp.workcenter.search_read').first, [
          ['id', '=', 7],
          [
            'active',
            'in',
            [true, false],
          ],
        ]);
        final schema = await service.schema();
        for (final field
            in odoo.kwargsOf('mrp.workcenter.search_read')['fields'] as List) {
          expect(schema.fields, contains(field));
        }
        for (final field
            in odoo.kwargsOf('mrp.workcenter.capacity.search_read')['fields']
                as List) {
          expect(schema.capacityFields, contains(field));
        }
      });
    }

    test('one that is gone is null, not an error', () async {
      installWorkCenterSchema(odoo, OdooVersion.v18);
      odoo.on('mrp.workcenter.search_read', (_) => <dynamic>[]);

      expect(
        await workCenterServiceFor(odoo, server: 'gone').loadDetail(99),
        isNull,
      );
    });

    test(
      'with no tags, alternatives or capacities asks for none of them',
      () async {
        installWorkCenter(odoo, OdooVersion.v18);
        odoo.on(
          'mrp.workcenter.search_read',
          (_) => [wcDetailRow(OdooVersion.v18, tags: [], alternatives: [])],
        );
        odoo.on('mrp.workcenter.capacity.search_read', (_) => <dynamic>[]);

        final detail = await workCenterServiceFor(
          odoo,
          server: 'bare',
        ).loadDetail(7);

        expect(detail?.tags, isEmpty);
        expect(detail?.alternatives, isEmpty);
        expect(odoo.callsTo('mrp.workcenter.tag.read'), isEmpty);
        expect(odoo.callsTo('mrp.workcenter.read'), isEmpty);
      },
    );
  });

  group('the pickers', () {
    test('working hours follow the company, as check_company does', () async {
      odoo.on(
        'resource.calendar.name_search',
        (_) => [
          [2, 'Standard 40 hours/week'],
          ['bad'],
        ],
      );

      final found = await workCenterServiceFor(
        odoo,
      ).searchCalendars(' std ', companyId: 5);

      expect(found.map((c) => c.name), ['Standard 40 hours/week']);
      // Positional: Odoo 20 renamed `args` to `domain`.
      expect(odoo.argsOf('resource.calendar.name_search'), [
        'std',
        [
          '|',
          ['company_id', '=', false],
          ['company_id', '=', 5],
        ],
        'ilike',
        WorkCenterService.pickerLimit,
      ]);
    });

    test('a work center cannot be offered as its own alternative', () async {
      odoo.on('mrp.workcenter.name_search', (_) => <dynamic>[]);

      await workCenterServiceFor(
        odoo,
      ).alternativeChoices(companyId: null, excludeId: 7);

      expect(odoo.argsOf('mrp.workcenter.name_search')[1], [
        ['company_id', '=', false],
        ['id', '!=', 7],
      ]);
    });

    test('products for a capacity come with their unit', () async {
      odoo.on(
        'product.product.name_search',
        (_) => [
          [21, 'Table'],
        ],
      );
      odoo.on(
        'product.product.read',
        (_) => [
          {
            'id': 21,
            'uom_id': [1, 'Units'],
            'product_tmpl_id': [20, 'Table'],
          },
        ],
      );

      final found = await workCenterServiceFor(odoo).searchProducts('tab');

      expect(found.single.name, 'Table');
      expect(found.single.uomName, 'Units');
      expect(odoo.argsOf('product.product.name_search')[1], [
        ['type', '!=', 'combo'],
        ['company_id', '=', false],
      ]);
    });

    test('no product found is no second request', () async {
      odoo.on('product.product.name_search', (_) => <dynamic>[]);

      expect(await workCenterServiceFor(odoo).searchProducts('zzz'), isEmpty);
      expect(odoo.callsTo('product.product.read'), isEmpty);
    });

    test('tags are searched by name', () async {
      odoo.on(
        'mrp.workcenter.tag.search_read',
        (_) => [
          {'id': 3, 'name': 'Heavy', 'color': 1},
        ],
      );

      final tags = await workCenterServiceFor(odoo).searchTags('hea');

      expect(tags.single.name, 'Heavy');
      expect(odoo.argsOf('mrp.workcenter.tag.search_read').first, [
        ['name', 'ilike', 'hea'],
      ]);
    });
  });

  group('a new work center', () {
    test(
      'starts from Odoo\'s own defaults, its working hours above all',
      () async {
        installWorkCenterSchema(odoo, OdooVersion.v18);
        odoo.on(
          'mrp.workcenter.default_get',
          (_) => {
            'resource_calendar_id': 2,
            'time_efficiency': 100.0,
            'oee_target': 85.0,
            'default_capacity': 1.0,
          },
        );
        odoo.on(
          'resource.calendar.read',
          (_) => [
            {'id': 2, 'display_name': 'Standard 40 hours/week'},
          ],
        );

        final draft = await workCenterServiceFor(
          odoo,
          server: 'new',
        ).newDraft();

        expect(draft.calendarId, 2);
        expect(draft.calendarName, 'Standard 40 hours/week');
        expect(draft.oeeTarget, 85);
        expect(draft.companyId, 1);
        // Only fields the server has are asked for.
        expect(
          odoo.argsOf('mrp.workcenter.default_get').first,
          containsAll(['resource_calendar_id', 'default_capacity']),
        );
      },
    );

    test('a refused default_get still gives a form to fill', () async {
      installWorkCenterSchema(odoo, OdooVersion.v19);
      odoo.on('mrp.workcenter.default_get', (_) => throw StateError('no'));

      final draft = await workCenterServiceFor(odoo, server: 'new2').newDraft();

      expect(draft.calendarId, isNull);
      expect(draft.timeEfficiency, 100);
      expect(draft.oeeTarget, 90);
    });

    test('being offline is not hidden behind the defaults', () async {
      installWorkCenterSchema(odoo, OdooVersion.v19);
      odoo.on(
        'mrp.workcenter.default_get',
        (_) => throw NoInternetException('No internet connection.'),
      );

      await expectLater(
        workCenterServiceFor(odoo, server: 'new3').newDraft(),
        throwsA(isA<NoInternetException>()),
      );
    });
  });

  group('writes', () {
    WorkCenterDraft draft() =>
        WorkCenterDraft(name: 'Assembly', calendarId: 2, companyId: 1);

    test('create sends the values of the version and returns the id', () async {
      installWorkCenterSchema(odoo, OdooVersion.v20);
      odoo.on('mrp.workcenter.create', (_) => 31);
      final service = workCenterServiceFor(odoo, server: 'w20');

      expect(await service.create(draft()..barcode = 'B-1'), 31);

      final values = odoo.argsOf('mrp.workcenter.create').first as Map;
      expect(values['name'], 'Assembly');
      expect(values['barcode'], 'B-1');
      expect(values.containsKey('default_capacity'), isFalse);
    });

    test('create reads an id given as a list', () async {
      installWorkCenterSchema(odoo, OdooVersion.v19);
      odoo.on('mrp.workcenter.create', (_) => [32]);

      expect(
        await workCenterServiceFor(odoo, server: 'w19').create(draft()),
        32,
      );
    });

    test('create that returns no id says so', () async {
      installWorkCenterSchema(odoo, OdooVersion.v19);
      odoo.on('mrp.workcenter.create', (_) => true);

      await expectLater(
        workCenterServiceFor(odoo, server: 'w19b').create(draft()),
        throwsA(isA<WorkCenterException>()),
      );
    });

    test(
      'update writes only what changed, and nothing when nothing did',
      () async {
        installWorkCenter(odoo, OdooVersion.v18);
        odoo.on('mrp.workcenter.write', (_) => true);
        final service = workCenterServiceFor(odoo, server: 'upd');
        final original = await service.loadDetail(7);
        if (original == null) fail('the fixture should load');

        await service.update(7, original, WorkCenterDraft.fromDetail(original));
        expect(odoo.callsTo('mrp.workcenter.write'), isEmpty);

        await service.update(
          7,
          original,
          WorkCenterDraft.fromDetail(original)..name = 'Renamed',
        );
        expect(odoo.argsOf('mrp.workcenter.write'), [
          [7],
          {'name': 'Renamed'},
        ]);
      },
    );

    test(
      'archive, unarchive and delete call the model\'s own methods',
      () async {
        for (final method in ['action_archive', 'action_unarchive', 'unlink']) {
          odoo.on('mrp.workcenter.$method', (_) => true);
        }
        final service = workCenterServiceFor(odoo);

        await service.archive(7);
        await service.unarchive(7);
        await service.delete(7);

        expect(odoo.methods, [
          'mrp.workcenter.action_archive',
          'mrp.workcenter.action_unarchive',
          'mrp.workcenter.unlink',
        ]);
      },
    );

    test(
      'duplicate returns the copy\'s id, whichever way the version answers',
      () async {
        final service = workCenterServiceFor(odoo);

        odoo.on('mrp.workcenter.copy', (_) => 40);
        expect(await service.duplicate(7), 40);

        odoo.on('mrp.workcenter.copy', (_) => [41]);
        expect(await service.duplicate(7), 41);

        odoo.on('mrp.workcenter.copy', (_) => false);
        await expectLater(
          service.duplicate(7),
          throwsA(isA<WorkCenterException>()),
        );
      },
    );
  });

  group('failures', () {
    test('offline fails at once, with no request', () async {
      final service = WorkCenterService(
        call: odoo.call,
        ensureOnline: () async =>
            throw NoInternetException('No internet connection.'),
        serverKey: () async => 'off',
        inGroup: (_) async => true,
      );

      await expectLater(
        service.loadWorkCenters(),
        throwsA(isA<NoInternetException>()),
      );
      await expectLater(service.delete(1), throwsA(isA<NoInternetException>()));
      expect(odoo.calls, isEmpty);
    });

    test('a stalled read gives up', () async {
      installWorkCenterSchema(odoo, OdooVersion.v18);
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => Completer<List<dynamic>>().future, // never answered
      );
      final service = WorkCenterService(
        call: odoo.call,
        ensureOnline: () async {},
        serverKey: () async => 'slow',
        inGroup: (_) async => true,
        readTimeout: const Duration(milliseconds: 20),
      );

      await expectLater(
        service.loadDetail(1),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('a stalled write warns that it may have gone through', () async {
      odoo.on('mrp.workcenter.unlink', (_) => Completer<bool>().future);
      final service = WorkCenterService(
        call: odoo.call,
        ensureOnline: () async {},
        serverKey: () async => 'slow2',
        inGroup: (_) async => true,
        writeTimeout: const Duration(milliseconds: 20),
      );

      await expectLater(
        service.delete(1),
        throwsA(
          isA<WorkCenterException>().having(
            (e) => e.message,
            'message',
            contains('may already have been saved'),
          ),
        ),
      );
    });

    test('a server\'s refusal reaches the caller untouched', () async {
      odoo.on('mrp.workcenter.unlink', (_) => throw StateError('still used'));

      await expectLater(workCenterServiceFor(odoo).delete(1), throwsStateError);
    });
  });
}
