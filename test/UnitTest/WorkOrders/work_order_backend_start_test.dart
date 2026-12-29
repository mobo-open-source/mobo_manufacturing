import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/WorkOrders/model/work_order.dart';
import 'package:mobo_manufacturing_app/WorkOrders/providers/work_order_provider.dart'
    show WorkOrderProvider;
import 'package:mobo_manufacturing_app/WorkOrders/service/work_order_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockService extends Mock implements WorkOrderService {}

/// The report: a work order started from Odoo's backend was not shown as
/// started in the app — the Start button stayed and the duration was frozen.
///
/// Whether a work order was running used to live only in a timer in memory that
/// the app's own Start button set. The server's `is_user_working` is the real
/// answer, and is what these tests make the app follow.
Map<String, dynamic> json(
  int id, {
  String state = 'ready',
  double duration = 0,
  bool isUserWorking = false,
}) => {
  'id': id,
  'name': 'Operation $id',
  'state': state,
  'production_id': [id, 'WH/MO/0000$id'],
  'workcenter_id': [1, 'Assembly'],
  'product_id': [1, 'Stool'],
  'qty_remaining': 1.0,
  'duration_expected': 30.0,
  'duration': duration,
  'working_state': 'normal',
  'is_user_working': isUserWorking,
};

WorkOrder wo(
  int id, {
  String state = 'ready',
  double duration = 0,
  bool isUserWorking = false,
  DateTime? since,
}) => WorkOrder.fromJson(
  json(id, state: state, duration: duration, isUserWorking: isUserWorking),
).withWorkingSince(since);

String odooTime(DateTime utc) =>
    utc.toIso8601String().substring(0, 19).replaceFirst('T', ' ');

void main() {
  group('WorkOrder', () {
    test('reads is_user_working', () {
      expect(WorkOrder.fromJson(json(1)).isUserWorking, isFalse);
      expect(
        WorkOrder.fromJson(json(1, isUserWorking: true)).isUserWorking,
        isTrue,
      );
    });

    test('a server that omits the field means not working', () {
      final map = json(1)..remove('is_user_working');
      expect(WorkOrder.fromJson(map).isUserWorking, isFalse);
    });

    test('parses Odoo datetimes as UTC, and `false` as nothing', () {
      expect(
        WorkOrder.parseOdooDateTime('2026-10-15 08:30:00'),
        DateTime.utc(2026, 10, 15, 8, 30),
      );
      expect(WorkOrder.parseOdooDateTime(false), isNull);
      expect(WorkOrder.parseOdooDateTime(''), isNull);
      expect(WorkOrder.parseOdooDateTime('not a date'), isNull);
    });

    test('elapsed time is the booked duration plus the running line', () {
      final started = DateTime.utc(2026, 10, 15, 8, 0);
      final now = DateTime.utc(2026, 10, 15, 8, 10, 30);
      // `duration` is in minutes: 5.5 min booked + 10 min 30 s running.
      final running = wo(1, duration: 5.5, isUserWorking: true, since: started);
      expect(running.elapsedAt(now), const Duration(minutes: 16));
    });

    test('a work order that is not running only has its booked time', () {
      final now = DateTime.utc(2026, 10, 15, 8, 10);
      final idle = wo(1, duration: 12.5);
      expect(idle.elapsedAt(now), const Duration(minutes: 12, seconds: 30));
    });

    test('running without a known start resumes from the booked time', () {
      final now = DateTime.utc(2026, 10, 15, 8, 10);
      final running = wo(1, duration: 3, isUserWorking: true);
      expect(running.elapsedAt(now), const Duration(minutes: 3));
    });

    test('a start in the future (device clock behind) counts as zero', () {
      final now = DateTime.utc(2026, 10, 15, 8, 0);
      final running = wo(
        1,
        duration: 3,
        isUserWorking: true,
        since: DateTime.utc(2026, 10, 15, 8, 5),
      );
      expect(running.elapsedAt(now), const Duration(minutes: 3));
    });
  });

  group('WorkOrderService', () {
    setUp(() => SharedPreferences.setMockInitialValues({'userId': 7}));

    test('asks the server for is_user_working', () async {
      final payloads = <Map<String, dynamic>>[];
      final service = WorkOrderService(
        call: (payload) async {
          payloads.add(payload);
          return payload['method'] == 'search_read' ? <dynamic>[] : 0;
        },
      );
      await service.fetchWorkOrdersPaginated(page: 0);
      final fields = payloads.first['kwargs']['fields'] as List;
      expect(fields, contains('is_user_working'));
    });

    test('looks up the start of the user\'s own running line', () async {
      final started = DateTime.utc(2026, 10, 15, 8, 0);
      final payloads = <Map<String, dynamic>>[];
      final service = WorkOrderService(
        call: (payload) async {
          payloads.add(payload);
          if (payload['model'] == 'mrp.workcenter.productivity') {
            return [
              {
                'id': 90,
                'workorder_id': [2, 'Operation 2'],
                'date_start': odooTime(started),
              },
            ];
          }
          return [json(1), json(2, state: 'progress', isUserWorking: true)];
        },
      );

      final items = await service.fetchWorkOrdersByIds([1, 2]);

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
      expect(items.firstWhere((w) => w.id == 2).workingSince, started);
      expect(items.firstWhere((w) => w.id == 1).workingSince, isNull);
    });

    test('reads no lines when nothing is running', () async {
      final models = <Object?>[];
      final service = WorkOrderService(
        call: (payload) async {
          models.add(payload['model']);
          return [json(1), json(2)];
        },
      );
      await service.fetchWorkOrdersByIds([1, 2]);
      expect(models, ['mrp.workorder']);
    });

    test('an unreadable line does not fail the list', () async {
      final service = WorkOrderService(
        call: (payload) async {
          if (payload['model'] == 'mrp.workcenter.productivity') {
            throw Exception('access denied');
          }
          return [json(2, state: 'progress', isUserWorking: true)];
        },
      );
      final items = await service.fetchWorkOrdersByIds([2]);
      expect(items.single.isUserWorking, isTrue);
      expect(items.single.workingSince, isNull);
    });
  });

  group('WorkOrderProvider', () {
    late _MockService service;
    late WorkOrderProvider provider;

    PaginatedWorkOrders page(List<WorkOrder> items) => PaginatedWorkOrders(
      items: items,
      totalCount: items.length,
      page: 0,
      itemsPerPage: 40,
    );

    void serverList(List<WorkOrder> items) {
      when(
        () => service.fetchWorkOrdersPaginated(
          page: any(named: 'page'),
          search: any(named: 'search'),
          domain: any(named: 'domain'),
        ),
      ).thenAnswer((_) async => page(items));
    }

    void serverRows(List<WorkOrder> items) {
      when(
        () => service.fetchWorkOrdersByIds(any()),
      ).thenAnswer((_) async => items);
    }

    setUp(() {
      service = _MockService();
      provider = WorkOrderProvider(service);
      when(() => service.usesBlockedState()).thenAnswer((_) async => false);
    });

    // The timer manager is a singleton; leave nothing behind for other tests.
    tearDown(() => provider.reset());

    test('a work order started in the backend runs here when loaded', () async {
      final started = DateTime.now().toUtc().subtract(
        const Duration(minutes: 10),
      );
      serverList([
        wo(
          1,
          state: 'progress',
          duration: 5,
          isUserWorking: true,
          since: started,
        ),
        wo(2),
      ]);

      await provider.loadWorkOrders(reset: true);

      expect(provider.isTimerRunning(1), isTrue);
      expect(provider.isTimerRunning(2), isFalse);
      // 5 min booked + ~10 min running.
      final elapsed = provider.getElapsedTime(1);
      expect(elapsed, greaterThanOrEqualTo(const Duration(minutes: 15)));
      expect(elapsed, lessThan(const Duration(minutes: 16)));
    });

    test('and is picked up by a refresh while the list is open', () async {
      serverList([wo(1), wo(2)]);
      await provider.loadWorkOrders(reset: true);
      expect(provider.isTimerRunning(1), isFalse);

      // Someone presses Start on #1 in Odoo.
      serverRows([
        wo(
          1,
          state: 'progress',
          isUserWorking: true,
          since: DateTime.now().toUtc(),
        ),
        wo(2),
      ]);
      await provider.refreshInPlace();

      expect(provider.isTimerRunning(1), isTrue);
      expect(provider.isTimerRunning(2), isFalse);
    });

    test('a work order paused in the backend stops counting here', () async {
      serverList([
        wo(
          1,
          state: 'progress',
          isUserWorking: true,
          since: DateTime.now().toUtc(),
        ),
      ]);
      await provider.loadWorkOrders(reset: true);
      expect(provider.isTimerRunning(1), isTrue);

      serverRows([wo(1, state: 'progress', duration: 2)]);
      await provider.refreshInPlace();

      expect(provider.isTimerRunning(1), isFalse);
    });

    test('a work order finished in the backend stops counting here', () async {
      serverList([
        wo(
          1,
          state: 'progress',
          isUserWorking: true,
          since: DateTime.now().toUtc(),
        ),
      ]);
      await provider.loadWorkOrders(reset: true);

      serverRows([wo(1, state: 'done', duration: 20)]);
      await provider.refreshInPlace();

      expect(provider.isTimerRunning(1), isFalse);
    });

    test('a work order that is finished is never shown as running', () async {
      // `is_user_working` cannot be true on a finished one, but a stale line
      // must not bring a timer back to life.
      serverList([wo(1, state: 'done', isUserWorking: true)]);
      await provider.loadWorkOrders(reset: true);
      expect(provider.isTimerRunning(1), isFalse);
    });

    test('a timer already running is left counting, not restarted', () async {
      serverList([wo(1)]);
      await provider.loadWorkOrders(reset: true);
      when(
        () => service.startWorkOrder(1),
      ).thenAnswer((_) async => {'success': true});
      serverRows([
        wo(
          1,
          state: 'progress',
          isUserWorking: true,
          since: DateTime.now().toUtc().subtract(const Duration(hours: 3)),
        ),
      ]);

      await provider.startWorkOrder(1, '00:00');
      final first = provider.getElapsedTime(1);
      await provider.refreshInPlace();

      // The refresh must not re-seed it to ~3 hours: it started a moment ago.
      expect(provider.isTimerRunning(1), isTrue);
      expect(
        provider.getElapsedTime(1) - first,
        lessThan(const Duration(seconds: 2)),
      );
      expect(provider.getElapsedTime(1), lessThan(const Duration(minutes: 1)));
    });

    test('a reply that predates a Start press does not undo it', () async {
      serverList([wo(1)]);
      await provider.loadWorkOrders(reset: true);
      when(
        () => service.startWorkOrder(1),
      ).thenAnswer((_) async => {'success': true});

      // The first read of the rows is slow and, when it was taken, #1 had not
      // been started yet.
      var firstRead = true;
      final slowReply = <WorkOrder>[wo(1)];
      when(() => service.fetchWorkOrdersByIds(any())).thenAnswer((_) async {
        if (firstRead) {
          firstRead = false;
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return slowReply;
        }
        return [
          wo(
            1,
            state: 'progress',
            isUserWorking: true,
            since: DateTime.now().toUtc(),
          ),
        ];
      });

      final background = provider.refreshInPlace();
      await provider.startWorkOrder(1, '00:00');
      await background;

      expect(provider.isTimerRunning(1), isTrue);
    });

    test('reset drops the timers of the account that left', () async {
      serverList([
        wo(
          1,
          state: 'progress',
          isUserWorking: true,
          since: DateTime.now().toUtc(),
        ),
      ]);
      await provider.loadWorkOrders(reset: true);
      expect(provider.isTimerRunning(1), isTrue);

      provider.reset();

      expect(provider.isTimerRunning(1), isFalse);
    });
  });
}
