import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';

/// The MO overview (and its PDF) read the cost of the produced product and of
/// every component. They used to read each whole product record one at a time
/// — images included — which left the overview on its placeholders; now it is
/// one request for the cost field alone.
void main() {
  final calls = <Map<String, dynamic>>[];
  var rows = <dynamic>[];

  MoFormService service() => MoFormService(
    call: (payload) async {
      calls.add(payload);
      return rows;
    },
  );

  setUp(() {
    calls.clear();
    rows = [];
  });

  test('asks once for all the products, and for the cost field only', () async {
    rows = [
      {'id': 4, 'standard_price': 2.5},
      {'id': 7, 'standard_price': 10.0},
    ];

    final costs = await service().loadUnitCosts([4, 7, 4, 7]);

    expect(calls, hasLength(1));
    final call = calls.single;
    expect(call['model'], 'product.product');
    expect(call['method'], 'search_read');
    expect((call['args'] as List).first, [
      [
        'id',
        'in',
        [4, 7],
      ],
    ]);
    final kwargs = call['kwargs'] as Map;
    expect(kwargs['fields'], ['standard_price']);
    expect(costs, {4: 2.5, 7: 10.0});
  });

  test('reads archived products too', () async {
    await service().loadUnitCosts([4]);

    final kwargs = calls.single['kwargs'] as Map;
    expect((kwargs['context'] as Map)['active_test'], isFalse);
  });

  test('an integer cost is a double, and an unset one is 0.0', () async {
    rows = [
      {'id': 4, 'standard_price': 3},
      {'id': 7, 'standard_price': null},
    ];

    final costs = await service().loadUnitCosts([4, 7]);

    expect(costs[4], 3.0);
    expect(costs[7], 0.0);
  });

  test('a product the server did not return has no entry', () async {
    rows = [
      {'id': 4, 'standard_price': 1.0},
    ];

    final costs = await service().loadUnitCosts([4, 9]);

    expect(costs.containsKey(9), isFalse);
    expect(costs[9] ?? 0.0, 0.0);
  });

  test('no products means no request', () async {
    expect(await service().loadUnitCosts([]), isEmpty);
    expect(await service().loadUnitCosts([null]), isEmpty);
    expect(calls, isEmpty);
  });

  test('a null id is left out of the request', () async {
    await service().loadUnitCosts([4, null]);

    expect((calls.single['args'] as List).first, [
      [
        'id',
        'in',
        [4],
      ],
    ]);
  });

  test('a reply that is not a list is no costs, not a crash', () async {
    rows = [];
    final svc = MoFormService(call: (_) async => false);

    expect(await svc.loadUnitCosts([4]), isEmpty);
  });
}
