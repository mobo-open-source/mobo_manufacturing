import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_work_order.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/work_order.dart';

/// `working_state` is read from the *work center*, so it says "blocked" for
/// every operation on a blocked machine — including ones that already finished.
void main() {
  group('MoWorkOrder blocked status', () {
    MoWorkOrder wo(String state, {String working = 'blocked'}) =>
        MoWorkOrder(id: 1, state: state, workingState: working);

    test(
      'a finished work order keeps Done although its work center is blocked',
      () {
        final done = wo('done');
        expect(done.showsBlockedStatus, isFalse);
        // The work center really is blocked: the menu must still offer Unblock.
        expect(done.isBlocked, isTrue);
      },
    );

    test('a cancelled work order is not shown as blocked either', () {
      expect(wo('cancel').showsBlockedStatus, isFalse);
    });

    test(
      'an active work order on a blocked work center still reads Blocked',
      () {
        for (final state in ['pending', 'waiting', 'ready', 'progress']) {
          expect(wo(state).showsBlockedStatus, isTrue, reason: state);
        }
      },
    );

    test('nothing reads Blocked when the work center is not blocked', () {
      expect(wo('ready', working: 'normal').showsBlockedStatus, isFalse);
    });
  });

  group('WorkOrder blocked status', () {
    WorkOrder wo(String status, {String working = 'blocked'}) => WorkOrder(
      id: 1,
      operation: 'op',
      workCenter: 'Drill 1',
      workCenterId: 1,
      product: 'p',
      quantity: 0,
      expectedDuration: 0,
      realDuration: 0,
      status: status,
      workingState: working,
    );

    test(
      'a finished work order keeps Done although its work center is blocked',
      () {
        final done = wo('done');
        expect(done.showsBlockedStatus, isFalse);
        expect(done.isBlocked, isTrue);
      },
    );

    test(
      'an active work order on a blocked work center still reads Blocked',
      () {
        expect(wo('ready').showsBlockedStatus, isTrue);
        expect(wo('progress').showsBlockedStatus, isTrue);
      },
    );
  });
}
