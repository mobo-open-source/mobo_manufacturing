import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/WorkOrders/service/work_order_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// A work order action that fails shows what Odoo said — the text of its
/// error — and never a leftover of the payload around it. The Start button used
/// to answer `}]`.
void main() {
  WorkOrderService failingWith(Object error) =>
      WorkOrderService(call: (_) async => throw error);

  /// The shape Odoo answers a refused action with, traceback and all.
  OdooException refusal(String message) => OdooException({
    'code': 200,
    'message': 'Odoo Server Error',
    'data': {
      'name': 'odoo.exceptions.UserError',
      'debug':
          'Traceback (most recent call last):\n'
          '  File "/odoo/addons/mrp/models/mrp_workorder.py", line 1, in '
          'button_start\n'
          '    raise UserError(msg)\n'
          'odoo.exceptions.UserError: $message\n',
      'message': message,
      'arguments': [message],
      'context': {},
    },
  });

  final actions =
      <String, Future<Map<String, dynamic>> Function(WorkOrderService)>{
        'start': (s) => s.startWorkOrder(1),
        'pause': (s) => s.pauseWorkOrder(1),
        'finish': (s) => s.stopWorkOrder(1),
        'unblock': (s) => s.unblockWorkOrder(1),
        'block': (s) =>
            s.blockWorkOrder(workCenterId: 1, reasonId: 1, description: 'x'),
      };

  for (final entry in actions.entries) {
    group('${entry.key} work order', () {
      test('shows only the message Odoo gave', () async {
        final result = await entry.value(
          failingWith(refusal('Please enter a lot number first.')),
        );

        expect(result['success'], isFalse);
        expect(result['error'], 'Please enter a lot number first.');
      });

      test('never answers with a leftover bracket', () async {
        for (final error in [
          OdooException('Cannot continue.\n}]'),
          OdooException('}]'),
        ]) {
          final result = await entry.value(failingWith(error));

          expect(result['success'], isFalse);
          expect(result['error'], isNot(contains('}')), reason: '$error');
          expect(result['error'], isNot(contains(']')), reason: '$error');
          expect(result['error'], isNotEmpty);
        }
      });

      test('says so when the server cannot be reached', () async {
        final result = await entry.value(
          failingWith(const SocketException('Connection refused')),
        );

        expect(
          result['error'],
          'Could not reach the server. Please check your connection and try again.',
        );
      });

      test('says so when the server is too slow', () async {
        final result = await entry.value(failingWith(TimeoutException('slow')));

        expect(
          result['error'],
          'The server took too long to answer. Please try again.',
        );
      });
    });
  }

  test(
    'keeps the specific wording when an error has no text of its own',
    () async {
      final result = await failingWith(
        OdooException({
          'code': 200,
          'message': 'Odoo Server Error',
          'data': {'name': 'odoo.exceptions.UserError'},
        }),
      ).startWorkOrder(1);

      expect(
        result['error'],
        'Failed to start work order, Please try again later',
      );
    },
  );

  test('a successful action has no error', () async {
    final service = WorkOrderService(call: (_) async => true);

    final result = await service.startWorkOrder(1);

    expect(result['success'], isTrue);
    expect(result.containsKey('error'), isFalse);
  });
}
