import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Scrap/model/scrap.dart';
import 'package:mobo_manufacturing_app/Scrap/service/scrap_move_service.dart';
import 'package:mobo_manufacturing_app/Scrap/service/scrap_service.dart';
import 'package:mobo_manufacturing_app/shared/models/scrap_result.dart';

/// Records every `call_kw` payload and answers from a table keyed by
/// `model.method`.
class _FakeOdoo {
  final calls = <Map<String, dynamic>>[];
  final handlers = <String, dynamic Function(Map<String, dynamic>)>{};

  Future<dynamic> call(Map<String, dynamic> payload) async {
    calls.add(payload);
    final key = '${payload['model']}.${payload['method']}';
    final handler = handlers[key];
    if (handler == null) throw StateError('Unexpected call: $key');
    return handler(payload);
  }

  void on(String key, dynamic Function(Map<String, dynamic>) handler) =>
      handlers[key] = handler;

  Map<String, dynamic> first(String key) =>
      calls.firstWhere((c) => '${c['model']}.${c['method']}' == key);

  List<String> get methods => [
    for (final c in calls) '${c['model']}.${c['method']}',
  ];
}

/// A scrap `stock.move` as Odoo 20 returns it from `search_read`.
Map<String, dynamic> scrapMove({
  int id = 7,
  dynamic reference = 'SP/00007',
  String state = 'done',
  List<int> lots = const [],
  dynamic production = false,
  dynamic rawProduction = false,
}) => {
  'id': id,
  'reference': reference,
  'quantity': 2.0,
  'state': state,
  'product_id': [12, 'Stool'],
  'date': '2026-05-01 10:00:00',
  'production_id': production,
  'raw_material_production_id': rawProduction,
  'origin': 'MO/0001',
  'company_id': [1, 'My Company'],
  'should_replenish_scrapped': true,
  'has_tracking': 'serial',
  'lot_ids': lots,
  'location_id': [8, 'WH/Stock'],
  'location_dest_id': [5, 'Virtual/Scrap'],
};

void main() {
  late _FakeOdoo odoo;

  setUp(() => odoo = _FakeOdoo());

  group('ScrapMoveService.isAvailable', () {
    // Odoo 20 deleted `stock.scrap` (stock/models has no stock_scrap.py there)
    // and added `stock.move.is_scrap`; 17-19 have no such field.
    test('probes stock.move.is_scrap', () async {
      final probed = <String>[];
      Future<bool> has(String model, String field) async {
        probed.add('$model.$field');
        return field == 'is_scrap';
      }

      expect(await ScrapMoveService.isAvailable(has), isTrue);
      expect(probed, ['stock.move.is_scrap']);
      expect(
        await ScrapMoveService.isAvailable((m, f) async => false),
        isFalse,
      );
    });
  });

  group('ScrapMoveService domains', () {
    test('list domain is the scrapped-moves action plus the filters', () {
      final domain = ScrapMoveService.listDomain(
        search: ' SP/0 ',
        productId: 12,
        filter: const ['done'],
      );
      expect(domain, [
        ['is_scrap', '=', true],
        ['reference', 'ilike', 'SP/0'],
        ['state', '=', 'done'],
        ['product_id', '=', 12],
      ]);
    });

    test('draft and date filters use the move fields', () {
      final domain = ScrapMoveService.listDomain(
        date: DateTime(2026, 5, 1),
        filter: const ['draft'],
      );
      expect(domain, [
        ['is_scrap', '=', true],
        ['state', '=', 'draft'],
        ['date', '>=', '2026-05-01 00:00:00'],
        ['date', '<=', '2026-05-01 23:59:59'],
      ]);
    });

    test('MO domain matches mrp.production.action_see_move_scrap', () {
      expect(ScrapMoveService.productionDomain(9), [
        '&',
        '|',
        ['raw_material_production_id', '=', 9],
        ['production_id', '=', 9],
        ['is_scrap', '=', true],
      ]);
    });
  });

  group('ScrapMoveService.normalize', () {
    test('reads a done move back into the stock.scrap shape', () {
      final record = ScrapMoveService.normalize(
        scrapMove(lots: [3, 4], production: [9, 'MO/0001']),
        {3: 'LOT-3', 4: 'LOT-4'},
      );
      expect(record['name'], 'SP/00007');
      expect(record['scrap_qty'], 2.0);
      expect(record['date_done'], '2026-05-01 10:00:00');
      expect(record['production_id'], [9, 'MO/0001']);
      expect(record['tracking'], 'serial');
      expect(record['should_replenish'], isTrue);
      expect(record['lot_id'], [3, 'LOT-3, LOT-4']);
      expect(record['scrap_location_id'], [5, 'Virtual/Scrap']);
    });

    test('a scrapped component hangs off raw_material_production_id', () {
      final record = ScrapMoveService.normalize(
        scrapMove(rawProduction: [9, 'MO/0001']),
      );
      expect(record['production_id'], [9, 'MO/0001']);
    });

    test('a draft move has no date and no reference yet', () {
      final record = ScrapMoveService.normalize(
        scrapMove(state: 'draft', reference: false),
      );
      expect(record['name'], 'New');
      expect(record['date_done'], false);
      expect(record['lot_id'], false);
      expect(record['production_id'], false);
    });

    test('the result parses as a ScrapItem', () {
      final item = ScrapItem.fromJson(
        ScrapMoveService.normalize(scrapMove(lots: [3]), {3: 'LOT-3'}),
      );
      expect(item.id, '7');
      expect(item.name, 'SP/00007');
      expect(item.product, 'Stool');
      expect(item.quantity, 2.0);
      expect(item.status, 'done');
      expect(item.tracking, 'serial');
      expect(item.lot, 'LOT-3');
      expect(item.lotId, 3);
      expect(item.location, 'WH/Stock');
      expect(item.scrapLocation, 'Virtual/Scrap');
      expect(item.replenish, isTrue);
    });
  });

  group('ScrapMoveService.toMoveValues', () {
    test('renames the stock.scrap keys', () {
      final values = ScrapMoveService.toMoveValues({
        'product_id': 12,
        'scrap_qty': 3.0,
        'date_done': '2026-05-01 10:00:00',
        'should_replenish': true,
        'origin': 'x',
      });
      expect(values, {
        'product_id': 12,
        'quantity': 3.0,
        'date': '2026-05-01 10:00:00',
        'should_replenish_scrapped': true,
        'origin': 'x',
      });
    });

    test('lot_id becomes a one-record lot_ids set, or clears them', () {
      expect(ScrapMoveService.toMoveValues({'lot_id': 5})['lot_ids'], [
        [
          6,
          0,
          [5],
        ],
      ]);
      expect(ScrapMoveService.toMoveValues({'lot_id': false})['lot_ids'], [
        [5, 0, 0],
      ]);
      expect(ScrapMoveService.toMoveValues({'lot_id': null})['lot_ids'], [
        [5, 0, 0],
      ]);
    });
  });

  group('ScrapMoveService.create', () {
    test(
      'mirrors mrp.production.action_scrap defaults for a running MO',
      () async {
        odoo.on(
          'mrp.production.read',
          (_) => [
            {
              'id': 9,
              'name': 'MO/0001',
              'state': 'confirmed',
              'company_id': [1, 'My Company'],
              'location_src_id': [8, 'WH/Stock'],
              'location_dest_id': [11, 'WH/Output'],
            },
          ],
        );
        odoo.on(
          'res.company.read',
          (_) => [
            {
              'id': 1,
              'scrap_location_id': [11, 'Virtual Locations/Scrap'],
            },
          ],
        );
        odoo.on('stock.move.create', (_) => 77);

        final id = await ScrapMoveService(odoo.call).create({
          'product_id': 12,
          'scrap_qty': 2.0,
          'should_replenish': false,
          'production_id': 9,
          'lot_id': 4,
        });

        expect(id, 77);
        final values = (odoo.first('stock.move.create')['args'] as List).first;
        expect(values, {
          'is_scrap': true,
          'product_id': 12,
          'quantity': 2.0,
          'should_replenish_scrapped': false,
          'production_id': 9,
          'lot_ids': [
            [
              6,
              0,
              [4],
            ],
          ],
          // A running MO scraps components from its components location.
          'location_id': 8,
          // Without it mrp fills the order's own destination and the "scrap"
          // books stock into the warehouse (verified live on Odoo 20).
          'location_dest_id': 11,
          'company_id': 1,
          'origin': 'MO/0001',
        });
        // Nothing from stock.scrap is sent: those keys do not exist on a move.
        expect(values, isNot(contains('scrap_qty')));
        expect(values, isNot(contains('lot_id')));
      },
    );

    test(
      'a done MO scraps its finished product from the output location',
      () async {
        odoo.on(
          'mrp.production.read',
          (_) => [
            {
              'id': 9,
              'name': 'MO/0001',
              'state': 'done',
              'company_id': [1, 'My Company'],
              'location_src_id': [8, 'WH/Stock'],
              'location_dest_id': [11, 'WH/Output'],
            },
          ],
        );
        odoo.on(
          'res.company.read',
          (_) => [
            {
              'id': 1,
              'scrap_location_id': [11, 'Virtual Locations/Scrap'],
            },
          ],
        );
        odoo.on('stock.move.create', (_) => 77);

        await ScrapMoveService(
          odoo.call,
        ).create({'product_id': 12, 'scrap_qty': 1.0, 'production_id': 9});

        final values = (odoo.first('stock.move.create')['args'] as List).first;
        expect(values['location_id'], 11);
        expect(values['location_dest_id'], 11);
        expect(values, isNot(contains('lot_ids')));
      },
    );

    test(
      'falls back to an inventory location when the company has none',
      () async {
        odoo.on(
          'res.company.read',
          (_) => [
            {'id': 1, 'scrap_location_id': false},
          ],
        );
        odoo.on('stock.location.search', (_) => [14]);
        odoo.on('stock.move.create', (_) => 77);

        await ScrapMoveService(
          odoo.call,
        ).create({'product_id': 12, 'scrap_qty': 1.0, 'company_id': 1});

        final search = odoo.first('stock.location.search');
        expect((search['args'] as List).first, [
          ['usage', '=', 'inventory'],
          [
            'company_id',
            'in',
            [1, false],
          ],
        ]);
        expect((search['kwargs'] as Map)['limit'], 1);
        final values = (odoo.first('stock.move.create')['args'] as List).first;
        expect(values['location_dest_id'], 14);
      },
    );

    test('a create without an order still sends the scrap location', () async {
      odoo.on(
        'res.company.read',
        (_) => [
          {
            'id': 1,
            'scrap_location_id': [11, 'Scrap'],
          },
        ],
      );
      odoo.on('stock.move.create', (_) => 77);

      await ScrapMoveService(
        odoo.call,
      ).create({'product_id': 12, 'scrap_qty': 1.0, 'company_id': 1});

      expect(odoo.methods, isNot(contains('mrp.production.read')));
      final values = (odoo.first('stock.move.create')['args'] as List).first;
      expect(values['location_dest_id'], 11);
      expect(values['is_scrap'], isTrue);
    });
  });

  group('ScrapMoveService.update production_id', () {
    Map<String, dynamic> current() => {
      'id': 7,
      'production_id': [9, 'MO/0001'],
      'raw_material_production_id': false,
      'location_id': [8, 'WH/Stock'],
      'location_dest_id': [11, 'Scrap'],
    };

    test(
      'an unchanged order is not sent (mrp would recompute the source)',
      () async {
        odoo.on('stock.move.read', (_) => [current()]);
        odoo.on('stock.move.write', (_) => true);

        await ScrapMoveService(
          odoo.call,
        ).update(7, {'production_id': 9, 'scrap_qty': 3.0});

        final values = (odoo.first('stock.move.write')['args'] as List)[1];
        expect(values, {'quantity': 3.0});
      },
    );

    test('a component scrap matches raw_material_production_id', () async {
      odoo.on(
        'stock.move.read',
        (_) => [
          {
            ...current(),
            'production_id': false,
            'raw_material_production_id': [9, 'MO/0001'],
          },
        ],
      );
      odoo.on('stock.move.write', (_) => true);

      await ScrapMoveService(odoo.call).update(7, {'production_id': 9});

      expect((odoo.first('stock.move.write')['args'] as List)[1], isEmpty);
    });

    test('a changed order is sent with the current locations pinned', () async {
      odoo.on('stock.move.read', (_) => [current()]);
      odoo.on('stock.move.write', (_) => true);

      await ScrapMoveService(odoo.call).update(7, {'production_id': 10});

      expect((odoo.first('stock.move.write')['args'] as List)[1], {
        'production_id': 10,
        'location_id': 8,
        'location_dest_id': 11,
      });
    });
  });

  group('ScrapMoveService.validate', () {
    ScrapMoveService service() => ScrapMoveService(odoo.call);

    test('calls action_scrap on the move', () async {
      odoo.on('stock.move.action_scrap', (_) => [7]);
      await service().validate(7);
      final call = odoo.first('stock.move.action_scrap');
      expect(call['args'], [
        [7],
      ]);
    });

    test('a returned recordset (id list) is a success', () async {
      odoo.on('stock.move.action_scrap', (_) => [7]);
      expect((await service().validate(7)).success, isTrue);
    });

    test('the insufficient-quantity action becomes a warning', () async {
      odoo.on(
        'stock.move.action_scrap',
        (_) => {
          'res_model': 'stock.warn.insufficient.qty.scrap',
          'name': 'Stool: Insufficient Quantity To Scrap',
          'context': {
            'default_product_id': 12,
            'default_location_id': 8,
            'default_scrap_move_id': 7,
            'default_quantity': 2.0,
            'default_product_uom_name': 'Units',
          },
        },
      );
      final result = await service().validate(7);
      expect(result.success, isFalse);
      expect(result.warning, isNotNull);
      expect(result.warning!.scrapId, 7);
      expect(result.warning!.productId, 12);
      expect(result.warning!.uomName, 'Units');
      expect(result.warning!.productName, 'Stool');
    });

    test('a server error carries its own message', () async {
      odoo.on(
        'stock.move.action_scrap',
        (_) => throw Exception('You must select a lot/serial number.'),
      );
      final result = await service().validate(7);
      expect(result.isError, isTrue);
      expect(result.error, contains('lot/serial number'));
    });
  });

  group('ScrapMoveService wizard', () {
    test('confirm links the wizard through scrap_move_id', () async {
      odoo.on('stock.warn.insufficient.qty.scrap.create', (_) => 31);
      odoo.on('stock.warn.insufficient.qty.scrap.action_done', (_) => [7]);

      final result = await ScrapMoveService(odoo.call).confirm(
        const InsufficientScrapWarning(
          scrapId: 7,
          productId: 12,
          locationId: 8,
          quantity: 2,
          uomName: 'Units',
        ),
      );

      expect(result.success, isTrue);
      final values =
          (odoo.first('stock.warn.insufficient.qty.scrap.create')['args']
                  as List)
              .first;
      expect(values['scrap_move_id'], 7);
      expect(values, isNot(contains('scrap_id')));
      expect(values['product_uom_name'], 'Units');
      expect(
        odoo.first('stock.warn.insufficient.qty.scrap.action_done')['args'],
        [
          [31],
        ],
      );
    });

    test('discard deletes the draft move, not a stock.scrap', () async {
      odoo.on('stock.move.unlink', (_) => true);
      expect(await ScrapMoveService(odoo.call).discard(7), isTrue);
      expect(odoo.methods, ['stock.move.unlink']);
    });
  });

  group('ScrapMoveService.update', () {
    test('writes the translated values onto the move', () async {
      odoo.on('stock.move.write', (_) => true);
      final result = await ScrapMoveService(
        odoo.call,
      ).update(7, {'scrap_qty': 4.0, 'lot_id': 3, 'company_id': 1});
      expect(result.success, isTrue);
      final call = odoo.first('stock.move.write');
      expect(call['args'], [
        [7],
        {
          'quantity': 4.0,
          'lot_ids': [
            [
              6,
              0,
              [3],
            ],
          ],
          'company_id': 1,
        },
      ]);
    });
  });

  group('InsufficientScrapWarning.fromAction', () {
    Map<String, dynamic> action(Map<String, dynamic> context) => {
      'res_model': 'stock.warn.insufficient.qty.scrap',
      'context': context,
    };

    test('reads default_scrap_id (Odoo 17-19)', () {
      final warning = InsufficientScrapWarning.fromAction(
        action({'default_scrap_id': 5}),
        scrapId: 1,
      );
      expect(warning!.scrapId, 5);
    });

    test('reads default_scrap_move_id (Odoo 20)', () {
      final warning = InsufficientScrapWarning.fromAction(
        action({'default_scrap_move_id': 8}),
        scrapId: 1,
      );
      expect(warning!.scrapId, 8);
    });

    test('falls back to the id the caller already holds', () {
      final warning = InsufficientScrapWarning.fromAction(
        action({}),
        scrapId: 1,
      );
      expect(warning!.scrapId, 1);
    });
  });

  group('ScrapService on Odoo 20', () {
    // `is_scrap` exists on `stock.move` only on Odoo 20.
    ScrapService service(int major) => ScrapService(
      call: odoo.call,
      hasField: (model, field) async =>
          major >= 20 && model == 'stock.move' && field == 'is_scrap',
    );

    test(
      'lists scrap moves, not stock.scrap, with the page and total',
      () async {
        odoo.on(
          'stock.move.search_read',
          (_) => [
            scrapMove(id: 7, lots: [3]),
            scrapMove(id: 8, state: 'draft', reference: false),
          ],
        );
        odoo.on('stock.move.read', (_) => []);
        odoo.on(
          'stock.lot.read',
          (_) => [
            {'id': 3, 'name': 'LOT-3'},
          ],
        );
        odoo.on('stock.move.search_count', (_) => 2);

        final (items, total) = await service(
          20,
        ).loadScrap(page: 1, search: 'SP', filter: const ['done']);

        expect(total, 2);
        expect(items.map((i) => i.id), ['7', '8']);
        expect(items.first.lot, 'LOT-3');
        expect(items.last.name, 'New');
        expect(odoo.methods, isNot(contains('stock.scrap.search_read')));

        final read = odoo.first('stock.move.search_read');
        final kwargs = read['kwargs'] as Map;
        expect(kwargs['offset'], ScrapService.itemsPerPage);
        expect(kwargs['limit'], ScrapService.itemsPerPage);
        expect(
          (read['args'] as List).first,
          containsAll([
            ['is_scrap', '=', true],
            ['reference', 'ilike', 'SP'],
            ['state', '=', 'done'],
          ]),
        );
      },
    );

    test('loads one scrap form as a stock.scrap-shaped record', () async {
      odoo.on('stock.move.search_read', (_) => [scrapMove(id: 7)]);

      final form = await service(20).loadScrapForm(7);

      expect(form, hasLength(1));
      expect(form!.first['scrap_qty'], 2.0);
      expect(form.first['name'], 'SP/00007');
    });

    test('validate uses action_scrap', () async {
      odoo.on('stock.move.action_scrap', (_) => [7]);
      final result = await service(20).validateScrap(7);
      expect(result.success, isTrue);
      expect(odoo.methods, ['stock.move.action_scrap']);
    });

    test('update writes stock.move', () async {
      odoo.on('stock.move.write', (_) => true);
      await service(20).updateScrap(7, {'scrap_qty': 1.0});
      expect(odoo.methods, ['stock.move.write']);
    });

    test('confirm uses scrap_move_id', () async {
      odoo.on('stock.warn.insufficient.qty.scrap.create', (_) => 31);
      odoo.on('stock.warn.insufficient.qty.scrap.action_done', (_) => true);
      await service(20).confirmScrap(
        const InsufficientScrapWarning(scrapId: 7, productId: 12, quantity: 1),
      );
      final values =
          (odoo.first('stock.warn.insufficient.qty.scrap.create')['args']
                  as List)
              .first;
      expect(values.containsKey('scrap_move_id'), isTrue);
    });
  });

  group('ScrapService on Odoo 19', () {
    test('still reads the location fields the list groups by', () {
      expect(
        ScrapService.scrapFields,
        containsAll(['location_id', 'scrap_location_id']),
      );
    });
  });
}
