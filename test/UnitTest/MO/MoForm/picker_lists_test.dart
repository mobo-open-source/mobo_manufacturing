import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/picker_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The pickers' lists stay small on a large database: only the fields shown,
/// up to a limit, and the rest is found by searching on the server.
void main() {
  late List<Map<String, dynamic>> calls;
  late Map<String, dynamic Function()> answers;
  late MoFormService service;

  setUp(() {
    SharedPreferences.setMockInitialValues({'url': 'a', 'database': 'demo'});
    MoFormService.clearCache();
    calls = [];
    answers = {};
    service = MoFormService(
      call: (payload) async {
        calls.add(payload);
        final answer = answers['${payload['model']}.${payload['method']}'];
        if (answer == null) throw StateError('Unexpected call: $payload');
        return answer();
      },
    );
  });

  group('What is read', () {
    test(
      'products, BoMs and users are limited; no list reads every field',
      () async {
        for (final model in [
          'product.product',
          'mrp.bom',
          'res.users',
          'mrp.workcenter',
        ]) {
          answers['$model.search_read'] = () => [
            {'id': 1, 'name': 'One', 'display_name': 'One'},
          ];
        }
        expect((await service.loadProducts()).single.name, 'One');
        expect((await service.loadBom()).single.name, 'One');
        expect((await service.loadUsers()).single.name, 'One');
        expect((await service.loadWorkCenters()).single.name, 'One');
        expect((await service.loadBomId(4)).single.name, 'One');

        for (final call in calls) {
          final kwargs = call['kwargs'] as Map;
          expect(kwargs['fields'], isNotEmpty, reason: '${call['model']}');
          expect((kwargs['fields'] as List).length, lessThan(5));
        }
        expect(
          [for (final call in calls) (call['kwargs'] as Map)['limit']],
          [
            MoFormService.pickerLimit,
            MoFormService.pickerLimit,
            MoFormService.pickerLimit,
            null, // every work center
            null, // every BoM of one product
          ],
        );
      },
    );
  });

  group('Products in memory', () {
    setUp(() {
      answers['product.product.search_read'] = () => [
        {'id': 1, 'name': 'Table', 'tracking': 'lot'},
      ];
    });

    test('opening more orders does not read them again', () async {
      await service.loadProducts();
      final again = await MoFormService(
        call: (_) => throw StateError('asked again'),
      ).loadProducts();

      expect(again.single.isTracked, isTrue);
      expect(calls, hasLength(1));
    });

    test('a refresh, another account or a failure does', () async {
      await service.loadProducts();
      await service.loadProducts(refresh: true);
      expect(calls, hasLength(2));

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('database', 'other');
      await service.loadProducts();
      expect(calls, hasLength(3));

      MoFormService.clearCache();
      answers['product.product.search_read'] = () => throw Exception('offline');
      expect(await service.loadProducts(), isEmpty);
      answers['product.product.search_read'] = () => [
        {'id': 1, 'name': 'Table'},
      ];
      expect(await service.loadProducts(), hasLength(1));
    });
  });

  group('Searching', () {
    List<Product> products(int count) => [
      for (var i = 0; i < count; i++) Product(id: i, name: '$i'),
    ];

    test('only when the loaded list may be missing some', () {
      expect(PickerSearches.products(products(3)), isNull);
      expect(
        PickerSearches.products(products(MoFormService.pickerLimit)),
        isNotNull,
      );
    });

    test('finds products as Odoo does, with their tracking', () async {
      answers['product.product.name_search'] = () => [
        [7, '[M8] Bolt'],
        [5, 'Bolt'],
      ];
      answers['product.product.read'] = () => [
        {'id': 7, 'display_name': '[M8] Bolt', 'tracking': 'serial'},
        {'id': 5, 'display_name': 'Bolt', 'tracking': 'none'},
      ];

      final found = await service.searchProducts('bolt');

      expect(found.map((p) => (p.id, p.name, p.isTracked)), [
        (7, '[M8] Bolt', true),
        (5, 'Bolt', false),
      ]);
      // Positional: `args` is called `domain` on Odoo 20.
      expect(calls.first['args'], ['bolt', <dynamic>[], 'ilike', 50]);
      expect(calls.last['args'][0], [7, 5]);
    });

    test('nothing found asks for nothing more', () async {
      answers['mrp.bom.name_search'] = () => <dynamic>[];
      expect(await service.searchBoms('zzz'), isEmpty);
      expect(calls, hasLength(1));
    });

    test('tells whether a product found that way is tracked', () async {
      answers['product.product.read'] = () => [
        {'id': 7, 'tracking': 'lot'},
      ];
      expect(await service.isProductTracked(7), isTrue);
    });
  });
}
