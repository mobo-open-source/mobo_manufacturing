import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Dashboard/services/settings_storage_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_lot_info.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_production_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/serial_wizard_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/produce_outcome.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/lot_picker_dialog.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/produce_wizard_dialogs.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/serial_numbers_dialog.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/mo_lot_serial_section.dart';
import 'package:mobo_manufacturing_app/shared/models/odoo_wizard_action.dart';
import 'package:mobo_manufacturing_app/shared/services/lot_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobo_manufacturing_app/shared/widgets/mobo/mobo_loader.dart';

class _MockForms extends Mock implements MoFormService {}

class _MockProduction extends Mock implements MoProductionService {}

class _MockSettings extends Mock implements SettingsStorageService {}

class _RecordingBloc extends MoFormBloc {
  final events = <MoFormEvent>[];

  _RecordingBloc(super.service, super.settings, {super.productionService});

  @override
  void add(MoFormEvent event) {
    events.add(event);
    // The real handlers would hit the (mocked) server; recording is enough.
  }
}

/// The default Material 3 splash is shader based, which `flutter test` cannot
/// load; a plain ripple behaves the same for these tests.
final _testTheme = ThemeData(splashFactory: InkRipple.splashFactory);

Map<String, dynamic> order({
  String state = 'confirmed',
  String tracking = 'serial',
  num qty = 1,
  dynamic lot = false,
  List<int>? lots,
  bool massProduce = false,
  int serialCount = 0,
}) => {
  'id': 46,
  'state': state,
  'product_tracking': tracking,
  'product_qty': qty,
  'qty_producing': 0.0,
  'lot_producing_id': lot,
  if (lots != null) 'lot_producing_ids': lots,
  'show_serial_mass_produce': massProduce,
  'serial_numbers_count': serialCount,
  'product_id': [12, 'Stool'],
  'company_id': [1, 'My Company'],
};

void main() {
  late _MockProduction production;
  late _RecordingBloc bloc;

  Future<void> pumpSection(
    WidgetTester tester,
    Map<String, dynamic> mo, {
    int major = 17,
    bool busy = false,
    List<LotOption> names = const [],
  }) async {
    when(() => production.serverMajor()).thenAnswer((_) async => major);
    when(
      () => production.loadProducingLots(any()),
    ).thenAnswer((_) async => names);

    bloc = _RecordingBloc(
      _MockForms(),
      _MockSettings(),
      productionService: production,
    );
    addTearDown(bloc.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: _testTheme,
        home: Scaffold(
          body: BlocProvider<MoFormBloc>.value(
            value: bloc,
            child: SingleChildScrollView(
              child: MoLotSerialSection(mo: mo, isBusy: busy),
            ),
          ),
        ),
      ),
    );
    // The busy bar animates forever, so it can never "settle".
    if (busy) {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    } else {
      await tester.pumpAndSettle();
    }
  }

  setUpAll(() {
    registerFallbackValue(
      MoLotInfo.fromMo(const {'state': 'confirmed'}, major: 17),
    );
  });

  setUp(() => production = _MockProduction());

  group('visibility', () {
    testWidgets('untracked product shows nothing', (tester) async {
      await pumpSection(tester, order(tracking: 'none'));
      expect(find.text('Lot/Serial Number'), findsNothing);
      expect(find.text('Serial Number'), findsNothing);
    });

    testWidgets('draft order shows nothing', (tester) async {
      await pumpSection(tester, order(state: 'draft'));
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.textContaining('Number'), findsNothing);
    });

    testWidgets('a serial product is labelled "Serial Number"', (tester) async {
      await pumpSection(tester, order());
      expect(find.text('Serial Number'), findsOneWidget);
    });

    testWidgets('a lot product is labelled "Lot/Serial Number"', (
      tester,
    ) async {
      await pumpSection(tester, order(tracking: 'lot', qty: 8));
      expect(find.text('Lot/Serial Number'), findsOneWidget);
    });
  });

  group('Odoo 17/18 - no lot yet', () {
    testWidgets('one compact row: Generate and Select beside the label', (
      tester,
    ) async {
      await pumpSection(tester, order());

      expect(find.text('Serial Number'), findsOneWidget);
      expect(find.text('Generate'), findsOneWidget);
      expect(find.text('Select'), findsOneWidget);
      // The actions replace the value, so there is no "Not set" beside them.
      expect(find.text('Not set'), findsNothing);
      expect(find.byTooltip('Clear'), findsNothing);
      // The reason is a short caption under the label, not a paragraph.
      expect(find.text('Required to finish'), findsOneWidget);
    });

    testWidgets('the whole field is one row, not a stack of rows', (
      tester,
    ) async {
      await pumpSection(tester, order());

      final label = tester.getRect(find.text('Serial Number'));
      final generate = tester.getRect(find.text('Generate'));
      final select = tester.getRect(find.text('Select'));
      // Label and both actions share a row (their vertical ranges overlap)…
      expect(generate.center.dy, closeTo(label.center.dy, 14));
      expect(select.center.dy, closeTo(label.center.dy, 14));
      // …with the actions to the right of the label.
      expect(generate.left, greaterThan(label.right));
      expect(select.left, greaterThan(generate.right));
    });

    testWidgets('Generate dispatches the generate event for this order', (
      tester,
    ) async {
      await pumpSection(tester, order());

      await tester.tap(find.text('Generate'));
      await tester.pump();

      expect(bloc.events, [const GenerateProducingLot(46)]);
    });

    testWidgets('Mass Produce shows when the server says so', (tester) async {
      await pumpSection(tester, order(qty: 5, massProduce: true));

      await tester.tap(find.text('Mass Produce'));
      await tester.pump();

      expect(bloc.events, [const OpenSerialMassProduce(46)]);
    });
  });

  group('Odoo 17/18 - lot set', () {
    testWidgets('shows the lot with small Change and Clear icons inline', (
      tester,
    ) async {
      await pumpSection(
        tester,
        order(tracking: 'lot', qty: 8, lot: [5, 'LOT-0005']),
      );

      expect(find.text('LOT-0005'), findsOneWidget);
      expect(find.byTooltip('Change'), findsOneWidget);
      expect(find.byTooltip('Clear'), findsOneWidget);
      expect(find.text('Generate'), findsNothing);
      expect(find.text('Required to finish'), findsNothing);
    });

    testWidgets('the value and its icons stay on the label\'s row', (
      tester,
    ) async {
      await pumpSection(
        tester,
        order(tracking: 'lot', qty: 8, lot: [5, 'LOT-0005']),
      );

      final label = tester.getRect(find.text('Lot/Serial Number'));
      final value = tester.getRect(find.text('LOT-0005'));
      final clear = tester.getRect(find.byTooltip('Clear'));
      expect(value.center.dy, closeTo(label.center.dy, 14));
      expect(clear.center.dy, closeTo(label.center.dy, 14));
      expect(clear.left, greaterThan(value.right));
    });

    testWidgets('Clear dispatches the clear event', (tester) async {
      await pumpSection(
        tester,
        order(tracking: 'lot', qty: 8, lot: [5, 'LOT-0005']),
      );

      await tester.tap(find.byTooltip('Clear'));
      await tester.pump();

      expect(bloc.events, [const ClearProducingLot(46)]);
    });
  });

  group('finished or busy', () {
    testWidgets('a done order shows its lot read-only', (tester) async {
      await pumpSection(tester, order(state: 'done', lot: [5, 'SN-0005']));

      expect(find.text('SN-0005'), findsOneWidget);
      expect(find.byType(InkWell), findsNothing);
      expect(find.byType(InkResponse), findsNothing);
    });

    testWidgets('a done order with no lot says Not set', (tester) async {
      await pumpSection(tester, order(state: 'done'));

      expect(find.text('Not set'), findsOneWidget);
    });

    testWidgets('shows a spinner in place of the controls while working', (
      tester,
    ) async {
      await pumpSection(tester, order(), busy: true);

      // The app's wave loader.
      expect(find.byType(MoboLoader), findsOneWidget);
      expect(find.text('Generate'), findsNothing);
      expect(find.text('Select'), findsNothing);
    });
  });

  group('Odoo 19', () {
    testWidgets('looks up the names of the ids', (tester) async {
      await pumpSection(
        tester,
        order(tracking: 'lot', qty: 8, lots: [4]),
        major: 19,
        names: const [LotOption(id: 4, name: 'LOT-0004')],
      );

      expect(find.text('LOT-0004'), findsOneWidget);
      // Read-only while set, so only Clear remains (no Change, no Generate).
      expect(find.byTooltip('Clear'), findsOneWidget);
      expect(find.byTooltip('Change'), findsNothing);
      expect(find.text('Generate'), findsNothing);
    });

    testWidgets('a serial batch shows a count and can add more serials', (
      tester,
    ) async {
      await pumpSection(
        tester,
        order(qty: 5, lots: [1, 2, 3], serialCount: 3),
        major: 19,
        names: const [
          LotOption(id: 1, name: 'SN001'),
          LotOption(id: 2, name: 'SN002'),
          LotOption(id: 3, name: 'SN003'),
        ],
      );

      expect(find.text('3 serials'), findsOneWidget);
      expect(find.byTooltip('View'), findsOneWidget);
      expect(find.text('Generate'), findsOneWidget);
      expect(find.text('Select'), findsNothing);
      expect(find.byTooltip('Clear'), findsNothing);

      // The count itself opens the list.
      await tester.tap(find.text('3 serials'));
      await tester.pumpAndSettle();
      expect(find.text('SN002'), findsOneWidget);
    });

    testWidgets('an empty lot order offers Generate (tooltip: Generate Lot)', (
      tester,
    ) async {
      await pumpSection(
        tester,
        order(tracking: 'lot', qty: 8, lots: const []),
        major: 19,
      );

      expect(find.text('Generate'), findsOneWidget);
      expect(find.byTooltip('Generate Lot'), findsOneWidget);
    });
  });

  group('Odoo 20', () {
    testWidgets('words the button as the 20 form does, in the tooltip', (
      tester,
    ) async {
      await pumpSection(tester, order(qty: 1, lots: const []), major: 20);

      expect(find.text('Generate'), findsOneWidget);
      expect(find.byTooltip('Generate Serial Numbers'), findsOneWidget);
    });

    testWidgets('does not claim a lot is required: Produce All creates it', (
      tester,
    ) async {
      await pumpSection(tester, order(qty: 1, lots: const []), major: 20);

      expect(find.text('Required to finish'), findsNothing);
    });

    testWidgets('19 still says a lot is required to finish', (tester) async {
      await pumpSection(tester, order(qty: 1, lots: const []), major: 19);

      expect(find.text('Required to finish'), findsOneWidget);
    });

    testWidgets('a serial batch offers Edit instead of Generate', (
      tester,
    ) async {
      await pumpSection(
        tester,
        order(qty: 5, lots: [1, 2], serialCount: 2),
        major: 20,
        names: const [
          LotOption(id: 1, name: 'SN001'),
          LotOption(id: 2, name: 'SN002'),
        ],
      );

      expect(find.text('Edit'), findsOneWidget);
      expect(find.byTooltip('Edit Serial Numbers'), findsOneWidget);
      expect(find.text('Generate'), findsNothing);
    });

    testWidgets('a single serial that is set cannot be edited, only cleared', (
      tester,
    ) async {
      await pumpSection(
        tester,
        order(qty: 1, lots: [1], serialCount: 1),
        major: 20,
        names: const [LotOption(id: 1, name: 'SN001')],
      );

      expect(find.text('Edit'), findsNothing);
      expect(find.byTooltip('Clear'), findsOneWidget);
    });
  });

  group('serial numbers dialog', () {
    late List<Map<String, dynamic>> calls;
    late SerialWizardService service;

    /// When set, `action_apply` waits for it — a call that is still in flight.
    Completer<void>? gate;

    setUp(() {
      calls = [];
      gate = null;
      service = SerialWizardService(
        call: (payload) async {
          calls.add(payload);
          switch ('${payload['model']}.${payload['method']}') {
            case 'mrp.production.read':
              return [
                {
                  'id': 46,
                  'display_name': 'WH/MO/00046',
                  'product_id': [12, 'Stool'],
                  'company_id': [1, 'My Company'],
                  'product_qty': 3.0,
                },
              ];
            case 'mrp.production.serials.create':
              return 3;
            case 'mrp.production.serials.read':
              return [
                {
                  'id': 3,
                  'lot_name': 'SN001',
                  'lot_quantity': 3,
                  'serial_numbers': '',
                },
              ];
            case 'mrp.production.serials.write':
              return true;
            case 'mrp.production.serials.action_apply':
              if (gate != null) await gate!.future;
              return {'type': 'ir.actions.act_window_close'};
          }
          throw StateError('Unexpected ${payload['method']}');
        },
      );
    });

    const action = OdooWizardAction(
      resModel: 'mrp.production.serials',
      context: {'default_production_id': 46},
    );

    Future<void> openDialog(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showSerialNumbersDialog(
                    context,
                    action: action,
                    service: service,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('prefills Odoo\'s suggestion and shows the order', (
      tester,
    ) async {
      await openDialog(tester);

      expect(find.text('Serial Numbers'), findsOneWidget);
      expect(find.textContaining('WH/MO/00046'), findsOneWidget);
      expect(find.text('0 / 3'), findsOneWidget);
      // Nothing to apply yet, so only the title's close icon is offered.
      expect(find.byIcon(Icons.close), findsOneWidget);
      expect(find.text('Apply'), findsNothing);
    });

    testWidgets(
      'Generate fills the box with the Odoo series and offers Apply',
      (tester) async {
        await openDialog(tester);

        await tester.tap(find.text('Generate'));
        await tester.pumpAndSettle();

        expect(find.text('3 / 3'), findsOneWidget);
        expect(find.text('Apply'), findsOneWidget);
        expect(find.text('Prepare MO'), findsOneWidget);
        final box = tester.widget<TextField>(
          find.widgetWithText(TextField, 'SN001\nSN002\nSN003'),
        );
        expect(box.controller!.text, 'SN001\nSN002\nSN003');
      },
    );

    testWidgets('refuses Generate without a first serial number', (
      tester,
    ) async {
      await openDialog(tester);

      await tester.enterText(find.widgetWithText(TextField, 'SN001').first, '');
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Please specify the first serial number you would like to use.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('refuses to generate more numbers than there are units', (
      tester,
    ) async {
      await openDialog(tester);

      // A stray extra zero must not make the phone build millions of names.
      await tester.enterText(
        find.widgetWithText(TextField, '3').first,
        '50000000',
      );
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();

      expect(
        find.text('There are more Serial Numbers than the Quantity to Produce'),
        findsOneWidget,
      );
      expect(find.text('0 / 3'), findsOneWidget, reason: 'box stays empty');
    });

    testWidgets('flags more numbers than the quantity and hides the buttons', (
      tester,
    ) async {
      await openDialog(tester);

      await tester.enterText(
        find.byWidgetPredicate((w) => w is TextField && w.minLines == 5),
        'A\nB\nC\nD',
      );
      await tester.pumpAndSettle();

      expect(
        find.text('There are more Serial Numbers than the Quantity to Produce'),
        findsOneWidget,
      );
      expect(find.text('Apply'), findsNothing);
    });

    testWidgets('system back is ignored while Odoo is applying the numbers', (
      tester,
    ) async {
      gate = Completer<void>();
      await openDialog(tester);
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Apply'));
      await tester.pump(); // the call is now in flight

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(
        find.text('Serial Numbers'),
        findsOneWidget,
        reason: 'leaving now would drop the answer of a call still running',
      );

      gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Serial Numbers'), findsNothing);
    });

    testWidgets('Apply sends the numbers to Odoo and closes the sheet', (
      tester,
    ) async {
      await openDialog(tester);
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      final write = calls.firstWhere(
        (c) => c['method'] == 'write' && c['model'] == 'mrp.production.serials',
      );
      expect(
        (write['args'] as List)[1],
        containsPair('serial_numbers', 'SN001\nSN002\nSN003'),
      );
      expect(calls.last['method'], 'action_apply');
      // Sheet closed.
      expect(find.text('Serial Numbers'), findsNothing);
    });
  });

  group('dialog look', () {
    testWidgets('the serial wizard is a white dialog, not a bottom sheet', (
      tester,
    ) async {
      final service = SerialWizardService(
        call: (payload) async {
          switch ('${payload['model']}.${payload['method']}') {
            case 'mrp.production.read':
              return [
                {
                  'id': 46,
                  'display_name': 'WH/MO/00046',
                  'product_id': [12, 'Stool'],
                  'company_id': [1, 'My Company'],
                  'product_qty': 3.0,
                },
              ];
            case 'mrp.production.serials.create':
              return 3;
            case 'mrp.production.serials.read':
              return [
                {
                  'id': 3,
                  'lot_name': 'SN001',
                  'lot_quantity': 3,
                  'serial_numbers': '',
                },
              ];
          }
          throw StateError('Unexpected ${payload['method']}');
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showSerialNumbersDialog(
                  context,
                  action: const OdooWizardAction(
                    resModel: 'mrp.production.serials',
                    context: {'default_production_id': 46},
                  ),
                  service: service,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
    });
  });

  group('lot picker dialog', () {
    final info = MoLotInfo.fromMo({
      'state': 'confirmed',
      'product_tracking': 'serial',
      'product_id': [12, 'Stool'],
      'company_id': [1, 'My Company'],
    }, major: 17);

    LotPickerResult? picked;

    Future<void> openPicker(WidgetTester tester) async {
      picked = null;
      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  picked = await showLotPickerDialog(
                    context,
                    service: production,
                    info: info,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    void stubSearch(List<LotOption> lots) => when(
      () => production.searchLots(
        any(),
        query: any(named: 'query'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer((_) async => lots);

    testWidgets('is a white dialog listing the lots with what is on hand', (
      tester,
    ) async {
      stubSearch(const [
        LotOption(id: 1, name: 'SN-0001', onHand: 1),
        LotOption(id: 2, name: 'SN-0002'),
      ]);
      await openPicker(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Select Serial Number'), findsOneWidget);
      expect(find.text('SN-0001'), findsOneWidget);
      expect(find.text('On hand: 1'), findsOneWidget);
      expect(find.text('On hand: 0'), findsOneWidget);
    });

    testWidgets('picking a row returns that lot', (tester) async {
      stubSearch(const [LotOption(id: 7, name: 'SN-0007')]);
      await openPicker(tester);

      await tester.tap(find.text('SN-0007'));
      await tester.pumpAndSettle();

      expect(picked?.lot?.id, 7);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a typed name that does not exist can be created', (
      tester,
    ) async {
      stubSearch(const []);
      await openPicker(tester);

      await tester.enterText(find.byType(TextField), 'SN-NEW');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create "SN-NEW"'));
      await tester.pumpAndSettle();

      expect(picked?.newName, 'SN-NEW');
      expect(picked?.lot, isNull);
    });

    testWidgets('does not offer to create what already exists', (tester) async {
      stubSearch(const [LotOption(id: 1, name: 'SN-0001')]);
      await openPicker(tester);

      await tester.enterText(find.byType(TextField), 'sn-0001');
      await tester.pumpAndSettle();

      expect(find.textContaining('Create "'), findsNothing);
    });

    testWidgets('says so and retries when the lots cannot be loaded', (
      tester,
    ) async {
      var attempts = 0;
      when(
        () => production.searchLots(
          any(),
          query: any(named: 'query'),
          limit: any(named: 'limit'),
        ),
      ).thenAnswer((_) async {
        if (attempts++ == 0) throw Exception('offline');
        return const [LotOption(id: 3, name: 'SN-0003')];
      });
      await openPicker(tester);

      expect(find.textContaining('Could not load'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('SN-0003'), findsOneWidget);
    });

    testWidgets('Cancel closes without a result', (tester) async {
      stubSearch(const []);
      await openPicker(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(picked, isNull);
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  group('produce wizards (backorder / consumption)', () {
    late _RecordingBloc wizardBloc;

    Future<void> openWizard(
      WidgetTester tester,
      OdooWizardAction action,
    ) async {
      wizardBloc = _RecordingBloc(
        _MockForms(),
        _MockSettings(),
        productionService: production,
      );
      addTearDown(wizardBloc.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showProduceWizard(
                  context,
                  bloc: wizardBloc,
                  moId: 46,
                  action: action,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    const backorder = OdooWizardAction(resModel: 'mrp.production.backorder');

    setUpAll(
      () => registerFallbackValue(const OdooWizardAction(resModel: 'x')),
    );

    testWidgets('backorder question is a clean white dialog', (tester) async {
      await openWizard(tester, backorder);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Create a Backorder'), findsOneWidget);
      expect(find.text('Create Backorder'), findsOneWidget);
      expect(find.text('No Backorder'), findsOneWidget);
      // Discarding is the title's close icon.
      expect(find.byIcon(Icons.close), findsOneWidget);
      expect(
        tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
    });

    testWidgets('Create backorder presses the wizard and reports the result', (
      tester,
    ) async {
      when(
        () => production.runWizard(any(), 'action_backorder'),
      ).thenAnswer((_) async => const ProduceDone());
      await openWizard(tester, backorder);

      await tester.tap(find.text('Create Backorder'));
      await tester.pumpAndSettle();

      verify(() => production.runWizard(any(), 'action_backorder')).called(1);
      final event = wizardBloc.events.single as ProduceOutcomeReceived;
      expect(event.moId, 46);
      expect(event.outcome, isA<ProduceDone>());
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('No Backorder presses the other button', (tester) async {
      when(
        () => production.runWizard(any(), 'action_close_mo'),
      ).thenAnswer((_) async => const ProduceDone());
      await openWizard(tester, backorder);

      await tester.tap(find.text('No Backorder'));
      await tester.pumpAndSettle();

      verify(() => production.runWizard(any(), 'action_close_mo')).called(1);
    });

    testWidgets('closing it leaves the order untouched', (tester) async {
      await openWizard(tester, backorder);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(wizardBloc.events.single, isA<DismissProduceWizard>());
      verifyNever(() => production.runWizard(any(), any()));
    });

    OdooWizardAction consumption(String mode) => OdooWizardAction(
      resModel: 'mrp.consumption.warning',
      context: {
        'default_mrp_consumption_warning_line_ids': [
          [
            0,
            0,
            {
              'product_id': 5,
              'consumption': mode,
              'product_expected_qty_uom': 4.0,
              'product_consumed_qty_uom': 6.0,
            },
          ],
        ],
      },
    );

    testWidgets('consumption warning lists what differs', (tester) async {
      when(
        () => production.productNames(any()),
      ).thenAnswer((_) async => {5: 'Cotton'});
      await openWizard(tester, consumption('warning'));

      expect(find.text('Consumption Warning'), findsOneWidget);
      expect(find.text('Cotton'), findsOneWidget);
      expect(find.text('Expected 4'), findsOneWidget);
      expect(find.text('Consumed 6'), findsOneWidget);
      expect(find.text('Confirm'), findsOneWidget);
      expect(find.text('Set Quantities & Validate'), findsOneWidget);
    });

    testWidgets('strict mode hides Confirm from a non-manager', (tester) async {
      when(() => production.productNames(any())).thenAnswer((_) async => {});
      when(
        () => production.userHasGroup('mrp.group_mrp_manager'),
      ).thenAnswer((_) async => false);
      await openWizard(tester, consumption('strict'));

      expect(find.text('Confirm'), findsNothing);
      expect(find.text('Force'), findsNothing);
      expect(find.text('Set Quantities & Validate'), findsOneWidget);
    });

    testWidgets('strict mode lets a manager force it', (tester) async {
      when(() => production.productNames(any())).thenAnswer((_) async => {});
      when(
        () => production.userHasGroup('mrp.group_mrp_manager'),
      ).thenAnswer((_) async => true);
      await openWizard(tester, consumption('strict'));

      expect(find.text('Force'), findsOneWidget);
    });

    testWidgets('an unknown wizard is reported, never treated as done', (
      tester,
    ) async {
      wizardBloc = _RecordingBloc(
        _MockForms(),
        _MockSettings(),
        productionService: production,
      );
      addTearDown(wizardBloc.close);
      late BuildContext captured;
      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: Builder(
            builder: (context) {
              captured = context;
              return const Scaffold();
            },
          ),
        ),
      );

      await showProduceWizard(
        captured,
        bloc: wizardBloc,
        moId: 46,
        action: const OdooWizardAction(
          resModel: 'quality.check.wizard',
          name: 'Quality Check',
        ),
      );

      final event = wizardBloc.events.single as ProduceOutcomeReceived;
      expect(event.outcome, isA<ProduceFailed>());
      expect(
        (event.outcome as ProduceFailed).message,
        contains('Quality Check'),
      );
    });
  });
}
