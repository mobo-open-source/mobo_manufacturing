import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_work_order.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/background_timer_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The report: a work order started from Odoo's backend was not shown as
/// started in the app. On the manufacturing order screen whether a work order
/// is running lived only in [BackgroundTimerService], set by this app's Start
/// button, so a start made anywhere else left the Start button and a frozen
/// duration; a timer persisted across a restart likewise kept counting for a
/// work order paused elsewhere.
///
/// The server's `is_user_working` is the real answer; these tests make the
/// timers follow it.
Map<String, dynamic> json(
  int id, {
  String state = 'ready',
  double duration = 0,
  bool isUserWorking = false,
}) => {
  'id': id,
  'name': 'Operation $id',
  'state': state,
  'workcenter_id': [1, 'Assembly'],
  'duration': duration,
  'duration_expected': 30.0,
  'working_state': 'normal',
  'is_user_working': isUserWorking,
};

MoWorkOrder wo(
  int id, {
  String state = 'ready',
  double duration = 0,
  bool isUserWorking = false,
  DateTime? since,
  DateTime? requestedAt,
}) =>
    MoWorkOrder.fromJson(
      json(id, state: state, duration: duration, isUserWorking: isUserWorking),
    ).withServerState(
      workingSince: since,
      requestedAt: requestedAt ?? DateTime.now(),
    );

String odooTime(DateTime utc) =>
    utc.toIso8601String().substring(0, 19).replaceFirst('T', ' ');

void main() {
  group('MoWorkOrder', () {
    test('reads is_user_working', () {
      expect(MoWorkOrder.fromJson(json(1)).isUserWorking, isFalse);
      expect(
        MoWorkOrder.fromJson(json(1, isUserWorking: true)).isUserWorking,
        isTrue,
      );
    });

    test('a server that omits the field means not working', () {
      final map = json(1)..remove('is_user_working');
      expect(MoWorkOrder.fromJson(map).isUserWorking, isFalse);
    });

    test('elapsed time is the booked duration plus the running line', () {
      final now = DateTime.utc(2026, 10, 15, 8, 10, 30);
      // `duration` is in minutes: 5.5 min booked + 10 min 30 s running.
      final running = wo(
        1,
        duration: 5.5,
        isUserWorking: true,
        since: DateTime.utc(2026, 10, 15, 8),
      );
      expect(running.elapsedAt(now), const Duration(minutes: 16));
    });

    test('not running, or no known start: only the booked time', () {
      final now = DateTime.utc(2026, 10, 15, 8, 10);
      expect(
        wo(1, duration: 12.5).elapsedAt(now),
        const Duration(minutes: 12, seconds: 30),
      );
      expect(
        wo(1, duration: 3, isUserWorking: true).elapsedAt(now),
        const Duration(minutes: 3),
      );
    });

    test('a start in the future (device clock behind) counts as zero', () {
      final running = wo(
        1,
        duration: 3,
        isUserWorking: true,
        since: DateTime.utc(2026, 10, 15, 8, 5),
      );
      expect(
        running.elapsedAt(DateTime.utc(2026, 10, 15, 8)),
        const Duration(minutes: 3),
      );
    });

    test('a finished work order should not run a timer', () {
      expect(wo(1, isUserWorking: true).shouldRunTimer, isTrue);
      expect(wo(1, state: 'done', isUserWorking: true).shouldRunTimer, isFalse);
      expect(
        wo(1, state: 'cancel', isUserWorking: true).shouldRunTimer,
        isFalse,
      );
      expect(wo(1).shouldRunTimer, isFalse);
    });
  });

  group('MoFormService.loadWorkOrders', () {
    setUp(() => SharedPreferences.setMockInitialValues({'userId': 7}));

    test('says since when the user has been running a work order', () async {
      final started = DateTime.utc(2026, 10, 15, 8);
      final payloads = <Map<String, dynamic>>[];
      final before = DateTime.now();
      final service = MoFormService(
        call: (payload) async {
          payloads.add(payload);
          switch (payload['model']) {
            case 'mrp.production':
              return [
                {
                  'id': 9,
                  'workorder_ids': [1, 2],
                },
              ];
            case 'mrp.workorder':
              return [json(1), json(2, state: 'progress', isUserWorking: true)];
            default:
              return [
                {
                  'id': 90,
                  'workorder_id': [2, 'Operation 2'],
                  'date_start': odooTime(started),
                },
              ];
          }
        },
      );

      final list = await service.loadWorkOrders(9);

      final second = list.firstWhere((w) => w.id == 2);
      expect(second.isUserWorking, isTrue);
      expect(second.workingSince, started);
      expect(list.firstWhere((w) => w.id == 1).workingSince, isNull);

      final lines = payloads.firstWhere(
        (p) => p['model'] == 'mrp.workcenter.productivity',
      );
      final domain = (lines['args'] as List).first as List;
      expect(
        domain,
        contains(
          equals([
            'workorder_id',
            'in',
            [2],
          ]),
        ),
      );
      expect(domain, contains(equals(['date_end', '=', false])));
      expect(domain, contains(equals(['user_id', '=', 7])));

      // Every row records when it was asked for, before the first request.
      for (final workOrder in list) {
        expect(workOrder.requestedAt, isNotNull);
        expect(workOrder.requestedAt!.isBefore(before), isFalse);
      }
    });

    test('reads no lines when nothing is running', () async {
      final models = <Object?>[];
      final service = MoFormService(
        call: (payload) async {
          models.add(payload['model']);
          if (payload['model'] == 'mrp.production') {
            return [
              {
                'id': 9,
                'workorder_ids': [1],
              },
            ];
          }
          return [json(1)];
        },
      );
      await service.loadWorkOrders(9);
      expect(models, ['mrp.production', 'mrp.workorder']);
    });

    test('an unreadable line does not fail the list', () async {
      final service = MoFormService(
        call: (payload) async {
          switch (payload['model']) {
            case 'mrp.production':
              return [
                {
                  'id': 9,
                  'workorder_ids': [2],
                },
              ];
            case 'mrp.workorder':
              return [json(2, state: 'progress', isUserWorking: true)];
            default:
              throw Exception('access denied');
          }
        },
      );
      final list = await service.loadWorkOrders(9);
      expect(list.single.isUserWorking, isTrue);
      expect(list.single.workingSince, isNull);
    });
  });

  group('BackgroundTimerService.syncWithServer', () {
    final timers = BackgroundTimerService();

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await timers.clearAllTimers();
    });
    tearDown(() => timers.clearAllTimers());

    test('a work order started in the backend runs here', () {
      final started = DateTime.now().toUtc().subtract(
        const Duration(minutes: 10),
      );
      timers.syncWithServer([
        wo(
          1,
          state: 'progress',
          duration: 5,
          isUserWorking: true,
          since: started,
        ),
        wo(2),
      ]);

      expect(timers.isWorkOrderRunning(1), isTrue);
      expect(timers.isWorkOrderRunning(2), isFalse);
      // 5 min booked + ~10 min running.
      final elapsed = timers.getDurationForWorkOrder(1);
      expect(elapsed, greaterThanOrEqualTo(const Duration(minutes: 15)));
      expect(elapsed, lessThan(const Duration(minutes: 16)));
    });

    test('a work order paused or finished in the backend stops here', () async {
      await timers.startWorkOrder(1);
      await timers.startWorkOrder(2);
      expect(timers.isWorkOrderRunning(1), isTrue);

      // Rows requested after both presses, so they are newer than them.
      final requestedAt = DateTime.now().add(const Duration(seconds: 1));
      timers.syncWithServer([
        wo(1, state: 'progress', duration: 2, requestedAt: requestedAt),
        wo(
          2,
          state: 'done',
          duration: 9,
          isUserWorking: true,
          requestedAt: requestedAt,
        ),
      ]);

      expect(timers.isWorkOrderRunning(1), isFalse);
      expect(timers.isWorkOrderRunning(2), isFalse);
    });

    test('a timer already running keeps counting, not re-seeded', () async {
      await timers.startWorkOrder(1);
      final requestedAt = DateTime.now().add(const Duration(seconds: 1));

      timers.syncWithServer([
        wo(
          1,
          state: 'progress',
          isUserWorking: true,
          since: DateTime.now().toUtc().subtract(const Duration(hours: 3)),
          requestedAt: requestedAt,
        ),
      ]);

      expect(timers.isWorkOrderRunning(1), isTrue);
      expect(
        timers.getDurationForWorkOrder(1),
        lessThan(const Duration(minutes: 1)),
      );
    });

    test('a row that predates a Start press does not undo it', () async {
      // The read began, then the user pressed Start; the row still says idle.
      final requestedAt = DateTime.now().subtract(const Duration(seconds: 2));
      await timers.startWorkOrder(1);

      timers.syncWithServer([wo(1, requestedAt: requestedAt)]);

      expect(timers.isWorkOrderRunning(1), isTrue);
    });

    test('a row that predates a Pause press does not undo it', () async {
      final requestedAt = DateTime.now().subtract(const Duration(seconds: 2));
      await timers.stopWorkOrder(1);

      // The row, read before the press, still says it is running.
      timers.syncWithServer([
        wo(
          1,
          state: 'progress',
          isUserWorking: true,
          since: DateTime.now().toUtc(),
          requestedAt: requestedAt,
        ),
      ]);

      expect(timers.isWorkOrderRunning(1), isFalse);
    });

    test('work orders not in the list are left alone', () async {
      await timers.startWorkOrder(5);
      timers.syncWithServer([wo(1)]);
      expect(timers.isWorkOrderRunning(5), isTrue);
    });
  });
}
