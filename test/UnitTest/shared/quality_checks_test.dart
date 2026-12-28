import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/quality/quality_check.dart';
import 'package:mobo_manufacturing_app/shared/quality/quality_check_service.dart';
import 'package:mobo_manufacturing_app/shared/quality/quality_checks_sheet.dart';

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

  List<String> get methods => [
    for (final c in calls) '${c['model']}.${c['method']}',
  ];
}

/// The fields of `quality.check` on an Odoo 18 server with Quality and the
/// work order integration.
const _fields = {
  'workorder_id',
  'title',
  'test_type',
  'quality_state',
  'note',
  'point_id',
  'measure',
  'tolerance_min',
  'tolerance_max',
  'norm_unit',
  'failure_message',
  'qty_done',
  'component_id',
  'product_tracking',
};

Map<String, dynamic> _row(
  int id,
  String type, {
  String state = 'none',
  String title = '',
}) => {
  'id': id,
  'title': title,
  'test_type': type,
  'quality_state': state,
  'note': '<p>Check the <b>legs</b></p>',
  'point_id': [3, 'Leg check'],
  'measure': 0.0,
  'tolerance_min': 9.5,
  'tolerance_max': 10.5,
  'norm_unit': 'mm',
  'failure_message': false,
  'qty_done': 0.0,
  'component_id': false,
  'product_tracking': 'none',
};

void main() {
  late _FakeOdoo odoo;
  QualityCheckService service({Set<String>? fields = _fields}) =>
      QualityCheckService(call: odoo.call, fieldsOf: (_) async => fields);

  setUp(() => odoo = _FakeOdoo());

  group('QualityCheck', () {
    test('what stops a work order from being finished, as Odoo decides', () {
      QualityCheck check(String type, [String state = 'none']) =>
          QualityCheck.fromJson(_row(1, type, state: state));

      // Odoo passes these itself on Done (`verify_quality_checks`).
      expect(check('instructions').blocksFinish, isFalse);
      expect(check('register_consumed_materials').blocksFinish, isFalse);
      expect(check('register_byproducts').blocksFinish, isFalse);
      // These it refuses to finish without.
      expect(check('passfail').blocksFinish, isTrue);
      expect(check('measure').blocksFinish, isTrue);
      expect(check('picture').blocksFinish, isTrue);
      expect(check('passfail', 'fail').blocksFinish, isFalse);
      expect(check('worksheet').canBeDoneInApp, isFalse);
    });

    test('reads the instruction as text and falls back to the point', () {
      final check = QualityCheck.fromJson(_row(1, 'measure'));
      expect(check.title, 'Leg check');
      expect(check.note, 'Check the legs');
      expect(check.toleranceText, '9.5 – 10.5 mm');
    });
  });

  group('QualityCheckService', () {
    test('no Quality app on the server: no checks, no request', () async {
      final checks = await service(fields: null).loadChecks(5);
      expect(checks, isNull);
      expect(odoo.calls, isEmpty);
    });

    test('reads the checks of the work order, only existing fields', () async {
      odoo.on('quality.check.search_read', (_) => [_row(1, 'passfail')]);

      final checks = await service(
        fields: {'workorder_id', 'title', 'test_type', 'quality_state'},
      ).loadChecks(5);

      expect(checks!.single.testType, 'passfail');
      final kwargs = odoo.calls.single['kwargs'] as Map;
      expect(kwargs['fields'], ['title', 'test_type', 'quality_state']);
      expect(odoo.calls.single['args'], [
        [
          ['workorder_id', '=', 5],
        ],
      ]);
    });

    test("Pass and Fail press the Shop Floor's buttons", () async {
      odoo
        ..on('quality.check.action_pass_and_next', (_) => true)
        ..on(
          'quality.check.action_fail_and_next',
          (_) => {
            'res_model': 'quality.check.wizard',
            'context': {
              'default_failure_message': '<p>Put the part aside.</p>',
            },
          },
        );

      expect(await service().pass(1), isNull);
      expect(await service().fail(2), 'Put the part aside.');
    });

    test('a server without the work order buttons uses do_pass', () async {
      odoo
        ..on(
          'quality.check.action_pass_and_next',
          (_) => throw Exception(
            "'quality.check' object has no attribute 'action_pass_and_next'",
          ),
        )
        ..on('quality.check.do_pass', (_) => true);

      await service().pass(1);

      expect(odoo.methods, [
        'quality.check.action_pass_and_next',
        'quality.check.do_pass',
      ]);
    });

    test('a measure is written, then Odoo judges it', () async {
      odoo
        ..on('quality.check.write', (_) => true)
        ..on('quality.check.do_measure', (_) => true);

      await service().measure(4, 10.1);

      expect(odoo.methods, ['quality.check.write', 'quality.check.do_measure']);
      expect((odoo.calls.first['args'] as List)[1], {'measure': 10.1});
    });

    test('a picture is written, then validated', () async {
      odoo
        ..on('quality.check.write', (_) => true)
        ..on('quality.check.action_next', (_) => true);

      await service().picture(4, 'aGVsbG8=');

      expect((odoo.calls.first['args'] as List)[1], {'picture': 'aGVsbG8='});
      expect(odoo.methods.last, 'quality.check.action_next');
    });
  });

  group('Finishing a work order', () {
    Widget host(Future<void> Function(BuildContext) onTap) => MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => onTap(context),
            child: const Text('finish'),
          ),
        ),
      ),
    );

    testWidgets('goes on at once when no check is left to do', (tester) async {
      odoo.on(
        'quality.check.search_read',
        (_) => [_row(1, 'instructions'), _row(2, 'passfail', state: 'pass')],
      );
      bool? result;
      await tester.pumpWidget(
        host((context) async {
          result = await ensureQualityChecksDone(
            context,
            workOrderId: 5,
            service: service(),
          );
        }),
      );
      await tester.tap(find.text('finish'));
      await tester.pumpAndSettle();

      expect(result, isTrue);
      expect(find.text('Quality Checks'), findsNothing);
    });

    testWidgets('asks for the checks first, then lets it finish', (
      tester,
    ) async {
      var state = 'none';
      odoo
        ..on(
          'quality.check.search_read',
          (_) => [
            _row(1, 'passfail', state: state, title: 'Legs are straight'),
          ],
        )
        ..on('quality.check.action_pass_and_next', (_) {
          state = 'pass';
          return true;
        });
      bool? result;
      await tester.pumpWidget(
        host((context) async {
          result = await ensureQualityChecksDone(
            context,
            workOrderId: 5,
            workOrderName: 'Assembly',
            service: service(),
          );
        }),
      );
      await tester.tap(find.text('finish'));
      await tester.pumpAndSettle();

      expect(find.text('Quality Checks'), findsOneWidget);
      expect(find.text('1. Legs are straight'), findsOneWidget);
      expect(find.text('Finish Work Order'), findsNothing);

      await tester.tap(find.text('Pass'));
      await tester.pumpAndSettle();

      expect(find.text('Passed'), findsOneWidget);
      await tester.tap(find.text('Finish Work Order'));
      await tester.pumpAndSettle();

      expect(result, isTrue);
    });

    testWidgets('closing the checks keeps the work order open', (tester) async {
      odoo.on('quality.check.search_read', (_) => [_row(1, 'measure')]);
      bool? result;
      await tester.pumpWidget(
        host((context) async {
          result = await ensureQualityChecksDone(
            context,
            workOrderId: 5,
            service: service(),
          );
        }),
      );
      await tester.tap(find.text('finish'));
      await tester.pumpAndSettle();

      expect(find.text('Accepted: 9.5 – 10.5 mm'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(result, isFalse);
    });

    testWidgets("a failed measure shows Odoo's message", (tester) async {
      var state = 'none';
      odoo
        ..on(
          'quality.check.search_read',
          (_) => [_row(1, 'measure', state: state)],
        )
        ..on('quality.check.write', (_) => true)
        ..on('quality.check.do_measure', (_) {
          state = 'fail';
          return {
            'res_model': 'quality.check.wizard',
            'context': {'default_warning_message': 'Out of tolerance.'},
          };
        });
      await tester.pumpWidget(
        host((context) async {
          await ensureQualityChecksDone(
            context,
            workOrderId: 5,
            service: service(),
          );
        }),
      );
      await tester.tap(find.text('finish'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '12');
      await tester.pump();
      await tester.tap(find.text('Validate'));
      await tester.pumpAndSettle();

      expect(find.text('Quality Check Failed'), findsOneWidget);
      expect(find.text('Out of tolerance.'), findsOneWidget);
    });

    testWidgets('while one check saves, the others keep their look', (
      tester,
    ) async {
      final saving = Completer<dynamic>();
      odoo
        ..on(
          'quality.check.search_read',
          (_) => [
            _row(1, 'passfail', title: 'Legs'),
            _row(2, 'passfail', title: 'Top'),
          ],
        )
        ..on('quality.check.action_pass_and_next', (_) => saving.future);
      await tester.pumpWidget(
        host((context) async {
          await ensureQualityChecksDone(
            context,
            workOrderId: 5,
            service: service(),
          );
        }),
      );
      await tester.tap(find.text('finish'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pass').first);
      await tester.pump();

      // The first check shows its loader; the second's buttons stay enabled
      // (not greyed) but a tap on them starts nothing.
      expect(find.text('Pass'), findsOneWidget);
      for (final button in tester.widgetList<ButtonStyleButton>(
        find.byWidgetPredicate(
          (w) => w is ElevatedButton || w is OutlinedButton,
        ),
      )) {
        expect(button.enabled, isTrue);
      }
      await tester.tap(find.text('Pass'), warnIfMissed: false);
      await tester.pump();
      expect(
        odoo.methods.where((m) => m == 'quality.check.action_pass_and_next'),
        hasLength(1),
      );

      saving.complete(true);
      await tester.pumpAndSettle();
    });
  });
}
