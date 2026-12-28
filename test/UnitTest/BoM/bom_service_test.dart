import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/model/bom_models.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_payload.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';
import 'package:mobo_manufacturing_app/shared/utils/odoo_error.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

import 'bom_fixtures.dart';

void main() {
  late FakeOdoo odoo;

  setUp(() {
    odoo = FakeOdoo();
    BomService.clearCache();
  });

  /// A `mrp.bom` row as `search_read` returns it.
  Map<String, dynamic> bomRow({
    int id = 7,
    dynamic code = 'T-1',
    String type = 'normal',
    bool active = true,
    String unitField = 'product_uom_id',
  }) => {
    'id': id,
    'code': code,
    'product_tmpl_id': [10, 'Table'],
    'product_id': false,
    'type': type,
    'product_qty': 2.0,
    unitField: [1, 'Units'],
    'company_id': [1, 'My Company'],
    'active': active,
    'sequence': 1,
    'bom_line_ids': [1, 2, 3],
    'byproduct_ids': [],
    'operation_ids': [9],
  };

  group('schema probe', () {
    test('asks the server once per model and remembers the answer', () async {
      installSchema(odoo, OdooVersion.v19);
      final service = serviceFor(odoo);

      final first = await service.schema();
      final second = await service.schema();

      expect(identical(first, second), isTrue);
      expect(odoo.methods.where((m) => m.endsWith('fields_get')), hasLength(6));
    });

    test('two screens asking at once share one probe', () async {
      installSchema(odoo, OdooVersion.v18);
      final service = serviceFor(odoo);

      await Future.wait([service.schema(), service.schema()]);

      expect(odoo.methods.where((m) => m.endsWith('fields_get')), hasLength(6));
    });

    // A probe that failed (the connection dropped) must not be remembered, or
    // the whole feature would stay broken until the app was restarted.
    test('a failed probe is retried on the next call', () async {
      installSchema(odoo, OdooVersion.v18);
      var failures = 1;
      odoo.on('mrp.bom.fields_get', (_) {
        if (failures-- > 0) throw TimeoutException('slow');
        return fieldsGetFor(OdooVersion.v18)['mrp.bom'];
      });
      final service = serviceFor(odoo);

      await expectLater(service.schema(), throwsA(isA<TimeoutException>()));
      final schema = await service.schema();

      expect(schema.bomUom, 'product_uom_id');
    });

    // The next account may be on another server, and another Odoo version.
    test('is kept per server', () async {
      installSchema(odoo, OdooVersion.v17);
      expect(
        (await serviceFor(odoo, server: 'a').schema()).bomUom,
        'product_uom_id',
      );

      installSchema(odoo, OdooVersion.v20);
      expect(
        (await serviceFor(odoo, server: 'a').schema()).bomUom,
        'product_uom_id',
        reason: 'cached for the same server',
      );
      expect((await serviceFor(odoo, server: 'b').schema()).bomUom, 'uom_id');
    });

    test('clearCache forgets it', () async {
      installSchema(odoo, OdooVersion.v17);
      final service = serviceFor(odoo);
      await service.schema();

      installSchema(odoo, OdooVersion.v20);
      BomService.clearCache();

      expect((await service.schema()).bomUom, 'uom_id');
    });
  });

  group('list', () {
    test('the domain follows Odoo\'s search view', () {
      expect(BomService.listDomain(), isEmpty);

      expect(BomService.listDomain(search: '  table '), [
        '|',
        '|',
        ['code', 'ilike', 'table'],
        ['product_tmpl_id', 'ilike', 'table'],
        ['bom_line_ids', 'ilike', 'table'],
      ]);

      expect(BomService.listDomain(types: ['normal', 'phantom']), [
        [
          'type',
          'in',
          ['normal', 'phantom'],
        ],
      ]);

      // Mentioning `active` is what makes Odoo show archived records.
      expect(BomService.listDomain(archivedOnly: true), [
        ['active', '=', false],
      ]);
    });

    test('the filters of the search view sit next to each other', () {
      expect(
        BomService.listDomain(
          search: 'tab',
          types: ['normal', 'phantom'],
          archivedOnly: true,
        ),
        [
          '|',
          '|',
          ['code', 'ilike', 'tab'],
          ['product_tmpl_id', 'ilike', 'tab'],
          ['bom_line_ids', 'ilike', 'tab'],
          [
            'type',
            'in',
            ['normal', 'phantom'],
          ],
          ['active', '=', false],
        ],
      );
    });

    test('grouping orders by the group so groups span pages cleanly', () {
      final v17 = schemaFor(OdooVersion.v17);
      final v20 = schemaFor(OdooVersion.v20);
      expect(BomService.listOrder(null, v17), 'sequence, id');
      expect(
        BomService.listOrder('product', v17),
        'product_tmpl_id, sequence, id',
      );
      expect(BomService.listOrder('type', v17), 'type, sequence, id');
      expect(BomService.listOrder('uom', v17), 'product_uom_id, sequence, id');
      expect(BomService.listOrder('uom', v20), 'uom_id, sequence, id');
    });

    for (final version in [OdooVersion.v17, OdooVersion.v20]) {
      test('loads a page with the fields of $version', () async {
        installSchema(odoo, version);
        final unit = version == OdooVersion.v20 ? 'uom_id' : 'product_uom_id';
        odoo.on('mrp.bom.search_read', (_) => [bomRow(unitField: unit)]);
        odoo.on('mrp.bom.search_count', (_) => 91);

        final page = await serviceFor(odoo).loadBoms(page: 2, search: 'tab');

        final kwargs = odoo.kwargsOf('mrp.bom.search_read');
        expect(kwargs['limit'], 40);
        expect(kwargs['offset'], 80);
        expect(kwargs['order'], 'sequence, id');
        expect(kwargs['fields'], contains(unit));
        expect(
          kwargs['fields'],
          isNot(contains(unit == 'uom_id' ? 'product_uom_id' : 'uom_id')),
        );
        // The count uses the same domain, so the pager adds up.
        expect(
          odoo.argsOf('mrp.bom.search_count'),
          odoo.argsOf('mrp.bom.search_read'),
        );

        expect(page.total, 91);
        expect(page.items.single.title, 'Table');
        expect(page.items.single.uomName, 'Units');
        expect(page.items.single.componentCount, 3);
        expect(page.items.single.operationCount, 1);
      });
    }

    test('an empty reference comes back as false and stays empty', () async {
      installSchema(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.search_read', (_) => [bomRow(code: false)]);
      odoo.on('mrp.bom.search_count', (_) => 1);

      final page = await serviceFor(odoo).loadBoms();

      expect(page.items.single.code, '');
    });

    test('an archived record is marked as such', () async {
      installSchema(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.search_read', (_) => [bomRow(active: false)]);
      odoo.on('mrp.bom.search_count', (_) => 1);

      expect((await serviceFor(odoo).loadBoms()).items.single.active, isFalse);
    });
  });

  group('detail', () {
    void installDetail({
      bool archived = false,
      List<Map<String, dynamic>> header = const [],
    }) {
      odoo.on(
        'mrp.bom.search_read',
        (_) => header.isNotEmpty ? header : [bomRow(active: !archived)],
      );
      odoo.on(
        'mrp.bom.line.search_read',
        (_) => [
          {
            'id': 1,
            'product_id': [21, 'Wood'],
            'product_tmpl_id': [20, 'Wood'],
            'product_qty': 4.0,
            'product_uom_id': [1, 'Units'],
            'sequence': 1,
            'operation_id': false,
            'child_bom_id': [3, 'Sub'],
          },
        ],
      );
      odoo.on(
        'mrp.bom.byproduct.search_read',
        (_) => [
          {
            'id': 5,
            'product_id': [30, 'Sawdust'],
            'product_qty': 1.0,
            'product_uom_id': [1, 'Units'],
            'cost_share': 10.0,
            'sequence': 1,
          },
        ],
      );
      odoo.on(
        'mrp.routing.workcenter.search_read',
        (_) => [
          {
            'id': 9,
            'name': 'Assemble',
            'workcenter_id': [4, 'Bench'],
            'time_cycle_manual': 90.0,
            'sequence': 100,
          },
        ],
      );
    }

    test('reads the header, components, by-products and operations', () async {
      installSchema(odoo, OdooVersion.v18);
      installDetail();

      final bom = (await serviceFor(odoo).loadDetail(7))!;

      expect(bom.productName, 'Table');
      expect(bom.components.single.productName, 'Wood');
      expect(bom.components.single.hasSubBom, isTrue);
      expect(bom.components.single.uomName, 'Units');
      expect(bom.byproducts.single.costShare, 10);
      expect(bom.operations.single.workcenterName, 'Bench');
      expect(bom.operations.single.durationMinutes, 90);

      // The rows of the BoM only, and the header whether archived or not.
      expect(odoo.argsOf('mrp.bom.line.search_read').first, [
        ['bom_id', '=', 7],
      ]);
      expect(odoo.argsOf('mrp.bom.search_read').first, [
        ['id', '=', 7],
        [
          'active',
          'in',
          [true, false],
        ],
      ]);
    });

    test('is null when the record is gone', () async {
      installSchema(odoo, OdooVersion.v18);
      installDetail(header: const []);
      odoo.on('mrp.bom.search_read', (_) => <dynamic>[]);

      expect(await serviceFor(odoo).loadDetail(7), isNull);
    });

    // Archiving a BoM archives its operations, and a plain search hides them.
    test('an archived BoM still shows its operations', () async {
      installSchema(odoo, OdooVersion.v18);
      installDetail(archived: true);

      await serviceFor(odoo).loadDetail(7);

      final operationCalls = odoo.callsTo('mrp.routing.workcenter.search_read');
      expect(operationCalls, hasLength(2));
      expect(
        (operationCalls.last['args'] as List).first,
        contains(
          equals([
            'active',
            'in',
            [true, false],
          ]),
        ),
      );
    });

    test('an active BoM reads its operations once', () async {
      installSchema(odoo, OdooVersion.v18);
      installDetail();

      await serviceFor(odoo).loadDetail(7);

      expect(odoo.callsTo('mrp.routing.workcenter.search_read'), hasLength(1));
    });

    test('Odoo 20 detail does not ask for consumption', () async {
      installSchema(odoo, OdooVersion.v20);
      installDetail();

      await serviceFor(odoo).loadDetail(7);

      expect(
        odoo.kwargsOf('mrp.bom.search_read')['fields'],
        isNot(contains('consumption')),
      );
    });
  });

  group('pickers', () {
    setUp(() {
      odoo.on(
        'product.template.name_search',
        (_) => [
          [10, 'Table'],
          [11, 'Chair'],
        ],
      );
      odoo.on(
        'product.template.read',
        (_) => [
          {
            'id': 10,
            'uom_id': [1, 'Units'],
          },
          {
            'id': 11,
            'uom_id': [2, 'Dozens'],
          },
        ],
      );
      odoo.on(
        'product.product.name_search',
        (_) => [
          [21, '[W1] Wood'],
        ],
      );
      odoo.on(
        'product.product.read',
        (_) => [
          {
            'id': 21,
            'uom_id': [3, 'kg'],
            'product_tmpl_id': [20, 'Wood'],
          },
        ],
      );
    });

    // Odoo 20 renamed name_search's `args` to `domain`; positional arguments
    // work with both.
    test('name_search is called positionally', () async {
      installSchema(odoo, OdooVersion.v20);

      await serviceFor(odoo).searchProducts('tab');

      final args = odoo.argsOf('product.template.name_search');
      expect(args[0], 'tab');
      expect(args[2], 'ilike');
      expect(args[3], 20);
      expect(odoo.callTo('product.template.name_search')['kwargs'], isEmpty);
    });

    test('finished product types follow the version', () async {
      installSchema(odoo, OdooVersion.v17);
      await serviceFor(odoo, server: 'v17').searchProducts('');
      expect((odoo.argsOf('product.template.name_search')[1] as List).first, [
        'type',
        'in',
        ['product', 'consu'],
      ]);

      odoo.calls.clear();
      installSchema(odoo, OdooVersion.v18);
      await serviceFor(odoo, server: 'v18').searchProducts('');
      expect((odoo.argsOf('product.template.name_search')[1] as List).first, [
        'type',
        '=',
        'consu',
      ]);
    });

    test('only products of the BoM\'s company (or of none) are offered', () {
      expect(BomService.companyDomain(3), [
        '|',
        ['company_id', '=', false],
        ['company_id', '=', 3],
      ]);
      // A BoM visible to all companies may only use company-less products.
      expect(BomService.companyDomain(null), [
        ['company_id', '=', false],
      ]);
    });

    test('keeps the server\'s order and brings each product\'s unit', () async {
      installSchema(odoo, OdooVersion.v18);

      final found = await serviceFor(odoo).searchProducts('');

      expect(found.map((p) => p.name), ['Table', 'Chair']);
      expect(found.first.templateId, 10);
      expect(found.first.uomId, 1);
      expect(found.last.uomName, 'Dozens');
    });

    test('a search with no hits makes no second call', () async {
      installSchema(odoo, OdooVersion.v18);
      odoo.on('product.template.name_search', (_) => <dynamic>[]);

      expect(await serviceFor(odoo).searchProducts('zzz'), isEmpty);
      expect(odoo.callsTo('product.template.read'), isEmpty);
    });

    test('components exclude the finished product and combos', () async {
      installSchema(odoo, OdooVersion.v18);

      final found = await serviceFor(
        odoo,
      ).searchComponents('wo', companyId: 1, excludeTemplateId: 10);

      expect(odoo.argsOf('product.product.name_search')[1], [
        ['type', '!=', 'combo'],
        '|',
        ['company_id', '=', false],
        ['company_id', '=', 1],
        ['product_tmpl_id', '!=', 10],
      ]);
      expect(found.single.templateId, 20);
      expect(found.single.uomName, 'kg');
    });

    test('variants are limited to the product\'s template', () async {
      installSchema(odoo, OdooVersion.v18);

      await serviceFor(odoo).searchVariants(10, 'red');

      expect(odoo.argsOf('product.product.name_search')[1], [
        ['product_tmpl_id', '=', 10],
      ]);
    });

    test('operation types are the manufacturing ones', () async {
      odoo.on(
        'stock.picking.type.name_search',
        (_) => [
          [5, 'Manufacturing'],
        ],
      );

      final types = await serviceFor(
        odoo,
      ).searchOperationTypes('', companyId: 1);

      expect(types.single, const BomChoice(5, 'Manufacturing'));
      expect(odoo.argsOf('stock.picking.type.name_search')[1], [
        ['code', '=', 'mrp_operation'],
        '|',
        ['company_id', '=', false],
        ['company_id', '=', 1],
      ]);
    });
  });

  group('units of measure', () {
    void installProduct({int templateId = 20}) {
      odoo.on(
        'product.product.read',
        (_) => [
          {
            'id': 21,
            'uom_id': [1, 'Units'],
            'product_tmpl_id': [templateId, 'Wood'],
          },
        ],
      );
    }

    // 17 and 18 group units into categories: any unit of the product's own.
    test('Odoo 17-18 offer the units of the product\'s category', () async {
      installSchema(odoo, OdooVersion.v18);
      installProduct();
      odoo.on(
        'uom.uom.search_read',
        (_) => [
          {'id': 1, 'name': 'Units'},
          {'id': 2, 'name': 'Dozens'},
        ],
      );

      final units = await serviceFor(odoo).uomChoices(21);

      expect(units.map((u) => u.name), ['Units', 'Dozens']);
      expect(odoo.argsOf('uom.uom.search_read').first, [
        [
          'category_id.uom_ids',
          'in',
          [1],
        ],
      ]);
      expect(odoo.callsTo('product.template.read'), isEmpty);
    });

    // The units of an Odoo 19 database, as `uom.uom.search_read` returns them
    // (`factor` is the size against the reference unit of the whole tree,
    // `relative_factor` against `relative_uom_id`).
    Map<String, dynamic> unit(
      int id,
      String name,
      String path,
      double factor, {
      double relativeFactor = 1,
      List<dynamic>? relativeTo,
    }) => {
      'id': id,
      'name': name,
      'parent_path': path,
      'factor': factor,
      'relative_factor': relativeFactor,
      'relative_uom_id': relativeTo ?? false,
    };

    List<Map<String, dynamic>> odooUnits() => [
      unit(1, 'Units', '1/', 1),
      unit(
        4,
        'Pack of 6',
        '1/4/',
        6,
        relativeFactor: 6,
        relativeTo: [1, 'Units'],
      ),
      unit(
        2,
        'Dozens',
        '1/2/',
        12,
        relativeFactor: 12,
        relativeTo: [1, 'Units'],
      ),
      unit(9, 'Hours', '9/', 1),
      unit(
        10,
        'Minutes',
        '9/10/',
        1 / 60,
        relativeFactor: 1 / 60,
        relativeTo: [9, 'Hours'],
      ),
      unit(20, 'g', '20/', 1),
      unit(
        21,
        'kg',
        '20/21/',
        1000,
        relativeFactor: 1000,
        relativeTo: [20, 'g'],
      ),
      unit(30, 'gal (US)', '30/', 3785.41),
    ];

    // 19 and 20 have no categories and the field has no domain: Odoo offers
    // every active unit — the product's family first, then the others, each
    // in the server's order.
    test('Odoo 19-20 offer every unit, the product\'s family first', () async {
      installSchema(odoo, OdooVersion.v20);
      installProduct();
      odoo.on(
        'uom.uom.read',
        (_) => [
          {'id': 1, 'name': 'Units', 'parent_path': '1/', 'factor': 1},
        ],
      );
      odoo.on('uom.uom.search_read', (_) => odooUnits().reversed.toList());
      odoo.on('decimal.precision.precision_get', (_) => 2);

      final units = await serviceFor(odoo).uomChoices(21);

      expect(units.map((u) => u.name), [
        // Units, Pack of 6, Dozens: the family, in the server's order (here
        // reversed, so this is not just the order of the fixture).
        'Dozens',
        'Pack of 6',
        'Units',
        // then every other unit, which Odoo offers too.
        'gal (US)',
        'kg',
        'g',
        'Minutes',
        'Hours',
      ]);
      // No domain: nothing is left out.
      expect(odoo.argsOf('uom.uom.search_read').first, isEmpty);
      expect(odoo.callsTo('product.template.read'), isEmpty);
    });

    // The muted text at the end of each row of Odoo's dropdown.
    test('each unit says how big it is next to the product\'s own', () async {
      installSchema(odoo, OdooVersion.v19);
      installProduct();
      odoo.on(
        'uom.uom.read',
        (_) => [
          {'id': 1, 'name': 'Units', 'parent_path': '1/', 'factor': 1},
        ],
      );
      odoo.on('uom.uom.search_read', (_) => odooUnits());
      odoo.on('decimal.precision.precision_get', (_) => 2);

      final units = await serviceFor(odoo).uomChoices(21);
      String? detail(String name) =>
          units.firstWhere((u) => u.name == name).detail;

      expect(detail('Units'), '', reason: 'its own unit has nothing to say');
      // In the product's family: against the unit it is defined by.
      expect(detail('Pack of 6'), '6 Units');
      expect(detail('Dozens'), '12 Units');
      // Another family: its size against the product's unit, to two decimals.
      expect(detail('Minutes'), '0.02 Units');
      expect(detail('Hours'), '1 Units');
      expect(detail('g'), '1 Units');
      expect(detail('kg'), '1000 Units');
      expect(detail('gal (US)'), '3785.41 Units');
    });

    test('the decimals follow the Product Unit precision', () async {
      installSchema(odoo, OdooVersion.v20);
      installProduct();
      odoo.on(
        'uom.uom.read',
        (_) => [
          {'id': 1, 'name': 'Units', 'parent_path': '1/', 'factor': 1},
        ],
      );
      odoo.on('uom.uom.search_read', (_) => odooUnits());
      odoo.on('decimal.precision.precision_get', (_) => 4);

      final units = await serviceFor(odoo).uomChoices(21);

      expect(
        units.firstWhere((u) => u.name == 'Minutes').detail,
        '0.0167 Units',
      );
      expect(odoo.argsOf('decimal.precision.precision_get'), ['Product Unit']);
    });

    // The text only helps choosing: a server that will not say its precision
    // must still get the whole list.
    test('a missing precision falls back to two decimals', () async {
      installSchema(odoo, OdooVersion.v20);
      installProduct();
      odoo.on(
        'uom.uom.read',
        (_) => [
          {'id': 1, 'name': 'Units', 'parent_path': '1/', 'factor': 1},
        ],
      );
      odoo.on('uom.uom.search_read', (_) => odooUnits());
      // no handler for precision_get: the call fails

      final units = await serviceFor(odoo).uomChoices(21);

      expect(units, hasLength(8));
      expect(units.firstWhere((u) => u.name == 'Minutes').detail, '0.02 Units');
    });

    test('the family is the root of a unit nested under another', () async {
      installSchema(odoo, OdooVersion.v19);
      // A product counted in boxes, a unit nested under crates.
      odoo.on(
        'product.product.read',
        (_) => [
          {
            'id': 21,
            'uom_id': [5, 'Box'],
            'product_tmpl_id': [20, 'Wood'],
          },
        ],
      );
      odoo.on(
        'uom.uom.read',
        (_) => [
          {'id': 5, 'name': 'Box', 'parent_path': '3/5/', 'factor': 10},
        ],
      );
      odoo.on(
        'uom.uom.search_read',
        (_) => [
          unit(1, 'Units', '1/', 1),
          unit(3, 'Crate', '3/', 100),
          unit(
            5,
            'Box',
            '3/5/',
            10,
            relativeFactor: 10,
            relativeTo: [3, 'Crate'],
          ),
        ],
      );
      odoo.on('decimal.precision.precision_get', (_) => 2);

      final units = await serviceFor(odoo).uomChoices(21);

      expect(units.map((u) => u.name), ['Crate', 'Box', 'Units']);
      // A crate is ten boxes: sized against the product's own unit.
      expect(units.first.detail, '10 Box');
    });

    // A unit without a readable family: nothing is grouped, but nothing is
    // dropped either.
    test('without a readable family every unit is still offered', () async {
      installSchema(odoo, OdooVersion.v20);
      installProduct();
      odoo.on('uom.uom.read', (_) => <dynamic>[]);
      odoo.on(
        'uom.uom.search_read',
        (_) => [
          {'id': 2, 'name': 'Dozens'},
          {'id': 1, 'name': 'Units'},
        ],
      );
      odoo.on('decimal.precision.precision_get', (_) => 2);

      final units = await serviceFor(odoo).uomChoices(21);

      expect(units.map((u) => u.name), ['Dozens', 'Units']);
      expect(units.every((u) => u.detail.isEmpty), isTrue);
    });

    // Odoo 17 and 18 restrict the field to the product's category and show
    // only the names.
    test(
      'Odoo 17-18 offer only the product\'s category, in the server\'s order',
      () async {
        installSchema(odoo, OdooVersion.v17);
        installProduct();
        odoo.on(
          'uom.uom.search_read',
          (_) => [
            {'id': 2, 'name': 'Dozens'},
            {'id': 1, 'name': 'Units'},
          ],
        );

        final units = await serviceFor(odoo).uomChoices(21);

        expect(units.map((u) => u.name), ['Dozens', 'Units']);
        expect(units.every((u) => u.detail.isEmpty), isTrue);
        expect(odoo.argsOf('uom.uom.search_read').first, [
          [
            'category_id.uom_ids',
            'in',
            [1],
          ],
        ]);
        expect(odoo.callsTo('decimal.precision.precision_get'), isEmpty);
      },
    );

    test('a template is read from product.template', () async {
      installSchema(odoo, OdooVersion.v19);
      odoo.on(
        'product.template.read',
        (_) => [
          {
            'id': 10,
            'uom_id': [1, 'Units'],
          },
        ],
      );
      odoo.on(
        'uom.uom.read',
        (_) => [
          {'id': 1, 'name': 'Units', 'parent_path': '1/', 'factor': 1},
        ],
      );
      odoo.on(
        'uom.uom.search_read',
        (_) => [
          {'id': 1, 'name': 'Units', 'parent_path': '1/', 'factor': 1},
        ],
      );
      odoo.on('decimal.precision.precision_get', (_) => 2);

      final units = await serviceFor(odoo).uomChoices(10, isTemplate: true);

      expect(units, [const BomChoice(1, 'Units')]);
      expect(odoo.callsTo('product.product.read'), isEmpty);
    });
  });

  group('writes', () {
    BomDraft table() => BomDraft(
      productTemplateId: 10,
      productName: 'Table',
      quantity: 2,
      uomId: 1,
      companyId: 1,
      consumption: 'warning',
    );

    test('create sends the version\'s payload and returns the id', () async {
      installSchema(odoo, OdooVersion.v20);
      odoo.on('mrp.bom.create', (_) => 42);

      final id = await serviceFor(odoo).create(table());

      expect(id, 42);
      final values = odoo.argsOf('mrp.bom.create').single as Map;
      expect(values['uom_id'], 1);
      expect(values.containsKey('consumption'), isFalse);
    });

    test('create accepts a list of ids, as call_kw may answer', () async {
      installSchema(odoo, OdooVersion.v19);
      odoo.on('mrp.bom.create', (_) => [43]);

      expect(await serviceFor(odoo).create(table()), 43);
    });

    test('create that is not confirmed is reported', () async {
      installSchema(odoo, OdooVersion.v19);
      odoo.on('mrp.bom.create', (_) => false);

      await expectLater(
        serviceFor(odoo).create(table()),
        throwsA(isA<BomException>()),
      );
    });

    test('update writes only the difference', () async {
      installSchema(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.write', (_) => true);
      const saved = BomDetail(
        id: 7,
        productTemplateId: 10,
        productName: 'Table',
        quantity: 2,
        uomId: 1,
        companyId: 1,
        consumption: 'warning',
      );
      final edited = BomDraft.fromDetail(saved)..quantity = 3;

      await serviceFor(odoo).update(7, saved, edited);

      expect(odoo.argsOf('mrp.bom.write'), [
        [7],
        {'product_qty': 3.0},
      ]);
    });

    test('update with nothing changed does not call the server', () async {
      installSchema(odoo, OdooVersion.v18);
      const saved = BomDetail(
        id: 7,
        productTemplateId: 10,
        productName: 'Table',
        consumption: 'warning',
      );

      await serviceFor(odoo).update(7, saved, BomDraft.fromDetail(saved));

      expect(odoo.callsTo('mrp.bom.write'), isEmpty);
    });

    test('archive, unarchive and delete name the record', () async {
      odoo.on('mrp.bom.action_archive', (_) => true);
      odoo.on('mrp.bom.action_unarchive', (_) => true);
      odoo.on('mrp.bom.unlink', (_) => true);
      final service = serviceFor(odoo);

      await service.archive(7);
      await service.unarchive(7);
      await service.delete(7);

      for (final call in odoo.calls) {
        expect(call['args'], [
          [7],
        ]);
      }
      expect(odoo.methods, [
        'mrp.bom.action_archive',
        'mrp.bom.action_unarchive',
        'mrp.bom.unlink',
      ]);
    });

    test(
      'duplicate returns the copy\'s id whichever way it is answered',
      () async {
        final service = serviceFor(odoo);

        odoo.on('mrp.bom.copy', (_) => 50);
        expect(await service.duplicate(7), 50);

        odoo.on('mrp.bom.copy', (_) => [51]);
        expect(await service.duplicate(7), 51);

        odoo.on('mrp.bom.copy', (_) => null);
        await expectLater(service.duplicate(7), throwsA(isA<BomException>()));
      },
    );

    // Odoo refuses to delete a BoM that running manufacturing orders use, and
    // the message is Odoo's own.
    test('a server refusal keeps its message', () async {
      odoo.on(
        'mrp.bom.unlink',
        (_) => throw OdooException({
          'code': 200,
          'message': 'Odoo Server Error',
          'data': {
            'name': 'odoo.exceptions.UserError',
            'message':
                'You can not delete a Bill of Material with running '
                'manufacturing orders.',
          },
        }),
      );

      try {
        await serviceFor(odoo).delete(7);
        fail('should have thrown');
      } catch (error) {
        expect(
          odooErrorMessage(error, fallback: 'fallback'),
          contains('running manufacturing orders'),
        );
      }
    });
  });

  group('offline and timeouts', () {
    Future<void> offline() async => throw NoInternetException('no network');

    test('a read fails at once when the device is offline', () async {
      final service = serviceFor(odoo, ensureOnline: offline);

      await expectLater(
        service.loadBoms(),
        throwsA(isA<NoInternetException>()),
      );
      await expectLater(
        service.loadDetail(7),
        throwsA(isA<NoInternetException>()),
      );
      // Not even the schema probe went out.
      expect(odoo.calls, isEmpty);
    });

    test('a write fails at once when the device is offline', () async {
      installSchema(odoo, OdooVersion.v18);
      // Online for the schema, offline for the write.
      var online = true;
      final service = serviceFor(
        odoo,
        ensureOnline: () async {
          if (!online) throw NoInternetException('no network');
        },
      );
      await service.schema();
      online = false;

      await expectLater(service.delete(7), throwsA(isA<NoInternetException>()));
      expect(odoo.callsTo('mrp.bom.unlink'), isEmpty);
    });

    test('the message for being offline is readable', () {
      expect(
        odooErrorMessage(NoInternetException('x'), fallback: 'fallback'),
        'No internet connection. Please check your network and try again.',
      );
    });

    test('a read that never answers gives up', () async {
      installSchema(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.search_read', (_) => Completer<dynamic>().future);
      odoo.on('mrp.bom.search_count', (_) => 0);
      final service = BomService(
        call: odoo.call,
        ensureOnline: () async {},
        serverKey: () async => 'slow',
        readTimeout: const Duration(milliseconds: 50),
      );

      await expectLater(service.loadBoms(), throwsA(isA<TimeoutException>()));
    });

    // A write that timed out may still have gone through; retrying it blindly
    // would create the record twice, so the message says to check first.
    test('a write that never answers says it may have been saved', () async {
      installSchema(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.create', (_) => Completer<dynamic>().future);
      final service = BomService(
        call: odoo.call,
        ensureOnline: () async {},
        serverKey: () async => 'slow-write',
        writeTimeout: const Duration(milliseconds: 50),
      );

      await expectLater(
        service.create(BomDraft(productTemplateId: 1, uomId: 1)),
        throwsA(
          isA<BomException>().having(
            (e) => e.message,
            'message',
            contains('may already have been saved'),
          ),
        ),
      );
    });
  });

  group('capabilities', () {
    test('reflect the groups the user is in', () async {
      final service = serviceFor(
        odoo,
        groups: {
          'mrp.group_mrp_manager',
          'mrp.group_mrp_routings',
          'base.group_multi_company',
        },
      );

      final caps = await service.capabilities();

      expect(caps.canManage, isTrue);
      expect(caps.hasRoutings, isTrue);
      expect(caps.isMultiCompany, isTrue);
      expect(caps.hasByproducts, isFalse);
      expect(caps.hasVariants, isFalse);
      expect(caps.hasOperationTypes, isFalse);
    });

    test('a plain manufacturing user may not manage', () async {
      final service = serviceFor(odoo, groups: {'mrp.group_mrp_user'});
      expect(await service.canManage(), isFalse);
    });
  });
}
