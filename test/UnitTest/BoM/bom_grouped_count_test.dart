import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_state.dart';
import 'package:mobo_manufacturing_app/BoM/model/bom_models.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';

import 'bom_fixtures.dart';

/// Odoo's grouped list is paged and counted by its groups: nine products with
/// ten bills of materials between them read "1-9 / 9", not "1-10 / 10".
void main() {
  late FakeOdoo odoo;

  setUp(() {
    odoo = FakeOdoo();
    BomService.clearCache();
    installSchema(odoo, OdooVersion.v18);
  });

  Map<String, dynamic> bom(
    int id,
    int templateId,
    String product, {
    String type = 'normal',
  }) => {
    'id': id,
    'code': false,
    'product_tmpl_id': [templateId, product],
    'product_id': false,
    'type': type,
    'product_qty': 1.0,
    'product_uom_id': [1, 'Units'],
    'company_id': [1, 'My Company'],
    'active': true,
    'sequence': 1,
    'bom_line_ids': [],
    'byproduct_ids': [],
    'operation_ids': [],
  };

  /// A server holding [table], already in the order the list asks for, that
  /// answers `id in [...]` like Odoo does.
  void serve(List<Map<String, dynamic>> table) {
    odoo.on('mrp.bom.search_read', (payload) {
      final domain = (payload['args'] as List).first as List;
      final byIds = domain.whereType<List>().where(
        (leaf) => leaf.length == 3 && leaf[0] == 'id' && leaf[1] == 'in',
      );
      if (byIds.isEmpty) return table;
      final ids = byIds.first[2] as List;
      return [
        for (final row in table)
          if (ids.contains(row['id'])) row,
      ];
    });
    odoo.on('mrp.bom.search_count', (_) => table.length);
  }

  /// Nine products, one of them with two bills of materials: ten records.
  List<Map<String, dynamic>> nineProductsTenBoms() => [
    bom(1, 101, 'Cable Management Box'),
    bom(2, 102, 'Desk Combination'),
    bom(3, 103, 'Drawer'),
    bom(4, 103, 'Drawer'),
    bom(5, 104, 'Plastic Laminate'),
    bom(6, 105, 'Stool'),
    bom(7, 106, 'Table'),
    bom(8, 107, 'Table Kit'),
    bom(9, 108, 'Table Top'),
    bom(10, 109, 'Wood Panel'),
  ];

  test('grouped by product, the total is the number of products', () async {
    serve(nineProductsTenBoms());

    final page = await serviceFor(odoo).loadBoms(groupBy: 'product');

    expect(page.total, 9);
    expect(page.items, hasLength(10));
    expect(odoo.callsTo('mrp.bom.search_count'), isEmpty);
  });

  test('not grouped, the total is still the number of records', () async {
    serve(nineProductsTenBoms());

    final page = await serviceFor(odoo).loadBoms();

    expect(page.total, 10);
    expect(odoo.callsTo('mrp.bom.search_count'), hasLength(1));
  });

  test('the groups are found with the filters of the list', () async {
    serve(nineProductsTenBoms());

    await serviceFor(odoo).loadBoms(
      groupBy: 'product',
      search: 'tab',
      types: ['normal'],
      archivedOnly: true,
    );

    final calls = odoo.callsTo('mrp.bom.search_read');
    final domainOfFirst = (calls.first['args'] as List).first as List;
    final domainOfPage = (calls.last['args'] as List).first as List;

    expect(calls.first['kwargs']['fields'], ['product_tmpl_id']);
    expect(calls.first['kwargs']['order'], 'product_tmpl_id, sequence, id');
    // The page keeps every filter, archived-only included, or it would find
    // none of the archived records it was told about.
    expect(domainOfPage, containsAll(domainOfFirst));
    expect(domainOfPage, contains(equals(['active', '=', false])));
  });

  test('a page is a page of groups, and never splits one', () async {
    // Forty-one products; the 40th has two bills of materials.
    final table =
        [
          for (var i = 1; i <= 41; i++) bom(i, 1000 + i, 'Product $i'),
          bom(100, 1040, 'Product 40'),
        ]..sort(
          (a, b) => (a['product_tmpl_id'][0] as int).compareTo(
            b['product_tmpl_id'][0] as int,
          ),
        );
    serve(table);
    final service = serviceFor(odoo);

    final first = await service.loadBoms(groupBy: 'product');
    final second = await service.loadBoms(groupBy: 'product', page: 1);

    expect(first.total, 41);
    expect(second.total, 41);
    // Forty groups, 41 records — the second record of the 40th stays with it.
    expect(first.items, hasLength(41));
    expect(second.items.map((i) => i.title), ['Product 41']);
  });

  test('grouped by type or by unit, groups are counted the same way', () async {
    serve([
      bom(1, 101, 'A', type: 'normal'),
      bom(2, 102, 'B', type: 'normal'),
      bom(3, 103, 'C', type: 'phantom'),
    ]);
    final service = serviceFor(odoo);

    expect((await service.loadBoms(groupBy: 'type')).total, 2);
    expect((await service.loadBoms(groupBy: 'uom')).total, 1);
  });

  test('a page past the last group is empty, with the total kept', () async {
    serve(nineProductsTenBoms());

    final page = await serviceFor(odoo).loadBoms(groupBy: 'product', page: 3);

    expect(page.items, isEmpty);
    expect(page.total, 9);
  });

  group('the groups on screen are the groups counted', () {
    List<BomItem> items(List<Map<String, dynamic>> rows) =>
        rows.map(BomItem.fromJson).toList();

    test('the loaded page shows as many groups as its total says', () {
      final rows = nineProductsTenBoms();
      final loaded = BomLoaded(
        query: const BomQuery(groupBy: 'product'),
        items: items(rows),
        total: 9,
      );

      expect(loaded.groups, hasLength(9));
      expect(loaded.groups[2].name, 'Drawer');
      expect(loaded.groups[2].items, hasLength(2));
    });

    test('two products with one name are two groups, as Odoo counts them', () {
      final loaded = BomLoaded(
        query: const BomQuery(groupBy: 'product'),
        items: items([bom(1, 101, 'Table'), bom(2, 102, 'Table')]),
        total: 2,
      );

      expect(loaded.groups, hasLength(2));
      expect(loaded.groups.map((g) => g.name), ['Table', 'Table']);
    });
  });
}
