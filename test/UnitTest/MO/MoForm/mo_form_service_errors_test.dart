import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/shared/utils/odoo_error.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the order is made of and the actions on it used to swallow every error
/// and answer `false` or an empty list, so the screen could not tell a refusal
/// or a dropped connection from an answer. They throw now.
void main() {
  const reason = 'Please unblock the work center to start the work order.';

  setUp(() => SharedPreferences.setMockInitialValues({}));

  MoFormService serviceAnswering(
    Future<dynamic> Function(Map<String, dynamic>) call,
  ) => MoFormService(
    call: call,
    serverMajor: () async => 18,
    hasField: (_, _) async => false,
  );

  /// Every action the order's screen offers, by name.
  final actions = <String, Future<dynamic> Function(MoFormService)>{
    'startWorkOrder': (s) => s.startWorkOrder(1, 7),
    'pauseWorkOrder': (s) => s.pauseWorkOrder(1, 7),
    'stopWorkOrder': (s) => s.stopWorkOrder(1, 7),
    'addProductToLine': (s) => s.addProductToLine(1, 2, 'Bolt', 3, 0, 9),
    'deleteProductMove': (s) => s.deleteProductMove(5),
    'updateConsume': (s) => s.updateConsume(5, true),
    'blockWorkOrder': (s) => s.blockWorkOrder(1, 7, 3, 5, 'jam'),
    'unblockWorkOrder': (s) => s.unblockWorkOrder(1, 7, 3),
    'confirmMo': (s) => s.confirmMo(1),
    'cancelMo': (s) => s.cancelMo(1),
    'updateManufacturingDetails': (s) =>
        s.updateManufacturingDetails({'product_qty': 2}, 1),
    'updateWorkOrderDetails': (s) => s.updateWorkOrderDetails({'name': 'Cut'}),
  };

  group("An action Odoo refuses gives the caller Odoo's reason", () {
    for (final MapEntry(key: name, value: action) in actions.entries) {
      test(name, () async {
        final service = serviceAnswering(
          (_) async => throw OdooException({
            'code': 200,
            'message': 'Odoo Server Error',
            'data': {
              'name': 'odoo.exceptions.UserError',
              'message': reason,
              'debug': 'Traceback (most recent call last): …',
            },
          }),
        );

        Object? error;
        try {
          await action(service);
        } catch (e) {
          error = e;
        }
        expect(odooErrorMessage(error, fallback: 'generic'), reason);
      });
    }
  });

  group('An action Odoo accepts completes', () {
    test('work order buttons, which answer None from Odoo 18', () async {
      final methods = <Object?>[];
      final service = serviceAnswering((payload) async {
        methods.add(payload['method']);
        expect(payload['args'], [
          [7],
        ]);
        return null;
      });

      await service.startWorkOrder(1, 7);
      await service.pauseWorkOrder(1, 7);
      await service.stopWorkOrder(1, 7);

      expect(methods, ['button_start', 'button_pending', 'button_finish']);
    });

    test('adding a component: Odoo answers true, not an id', () async {
      final service = serviceAnswering((_) async => true);
      await service.addProductToLine(1, 2, 'Bolt', 3, 0, 9);
    });
  });

  /// Every loader behind a part of the order, by name.
  final loaders = <String, Future<List<dynamic>> Function(MoFormService)>{
    'loadMo': (s) => s.loadMo(1),
    'loadProductMoves': (s) => s.loadProductMoves(1),
    'loadWorkOrders': (s) => s.loadWorkOrders(1),
    'loadStockScrap': (s) => s.loadStockScrap(1),
    'loadUnbuildOrders': (s) => s.loadUnbuildOrders(1),
    'loadProductScrap': (s) => s.loadProductScrap([
      {'id': 1, 'state': 'progress'},
    ], <StockMove>[]),
  };

  group('A loader', () {
    for (final MapEntry(key: name, value: load) in loaders.entries) {
      test('$name throws when the server cannot be reached', () async {
        final service = serviceAnswering(
          (_) async => throw const SocketException('Connection refused'),
        );
        await expectLater(load(service), throwsA(isA<SocketException>()));
      });

      test('$name answers an empty list when there is nothing', () async {
        final service = serviceAnswering(
          (payload) async =>
              payload['model'] == 'mrp.production' && name != 'loadMo'
              ? [
                  {'id': 1, 'move_raw_ids': <int>[], 'workorder_ids': <int>[]},
                ]
              : <dynamic>[],
        );
        expect(await load(service), isEmpty);
      });
    }
  });
}
