import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Dashboard/services/settings_storage_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_state.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/component_lot_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/component_lots_dialog.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/edit_product_line_dialog.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/product_table_widget.dart';
import 'package:mocktail/mocktail.dart';

class _MockForms extends Mock implements MoFormService {}

class _MockSettings extends Mock implements SettingsStorageService {}

class _RecordingBloc extends MoFormBloc {
  final events = <MoFormEvent>[];

  _RecordingBloc(super.service, super.settings);

  /// The order on screen, so actions that read it (the lots dialog needs the
  /// order id) have something to read.
  @override
  MoFormState get state => const MoFormState(
    moItem: [
      {'id': 46, 'state': 'confirmed'},
    ],
  );

  @override
  void add(MoFormEvent event) => events.add(event);
}

/// The default Material 3 splash is shader based, which `flutter test` cannot
/// load; a plain ripple behaves the same for these tests.
final _testTheme = ThemeData(splashFactory: InkRipple.splashFactory);

/// A small in-memory Odoo: the move lines of component move 77 and the stock
/// available for it. Every call is recorded.
class _FakeStock {
  final calls = <Map<String, dynamic>>[];

  /// Current `stock.move.line` rows of the move.
  final lines = <Map<String, dynamic>>[
    {
      'id': 1,
      'lot_id': [5, 'SN-0005'],
      'lot_name': false,
      'quantity': 1.0,
      'location_id': [8, 'WH/Stock'],
      'product_uom_id': [1, 'Units'],
    },
  ];

  double planned = 3;
  var nextLineId = 10;

  final quants = <Map<String, dynamic>>[
    {
      'id': 900,
      'lot_id': [5, 'SN-0005'],
      'location_id': [8, 'WH/Stock'],
      'quantity': 1.0,
      'available_quantity': 0.0,
    },
    {
      'id': 901,
      'lot_id': [6, 'SN-0006'],
      'location_id': [8, 'WH/Stock'],
      'quantity': 1.0,
      'available_quantity': 1.0,
    },
  ];

  Future<dynamic> call(Map<String, dynamic> payload) async {
    calls.add(payload);
    final key = '${payload['model']}.${payload['method']}';
    final args = payload['args'] as List;
    switch (key) {
      case 'stock.move.line.search_read':
        return [for (final l in lines) Map<String, dynamic>.from(l)];
      case 'stock.move.read':
        final consumed = lines.fold<double>(
          0,
          (sum, l) => sum + (l['quantity'] as num).toDouble(),
        );
        return [
          {'id': 77, 'product_uom_qty': planned, 'quantity': consumed},
        ];
      case 'stock.quant.search_read':
        return quants;
      case 'stock.move.line.create':
        final vals = args.first as Map;
        final quant = quants.firstWhere((q) => q['id'] == vals['quant_id']);
        lines.add({
          'id': nextLineId++,
          'lot_id': quant['lot_id'],
          'lot_name': false,
          'quantity': vals['quantity'] ?? 1.0,
          'location_id': quant['location_id'],
          'product_uom_id': [1, 'Units'],
        });
        return nextLineId - 1;
      case 'stock.move.line.write':
        final id = (args[0] as List).first;
        final vals = args[1] as Map;
        lines.firstWhere((l) => l['id'] == id)['quantity'] = vals['quantity'];
        return true;
      case 'stock.move.line.unlink':
        lines.removeWhere((l) => l['id'] == (args[0] as List).first);
        return true;
      case 'stock.move.write':
        final vals = args[1] as Map;
        final commands = vals['move_line_ids'];
        if (commands is List) {
          // The web client's DELETE / CREATE commands, applied in order.
          for (final command in commands.cast<List>()) {
            if (command.first == 2) {
              lines.removeWhere((l) => l['id'] == command[1]);
            } else if (command.first == 0) {
              final line = command[2] as Map;
              lines.add({
                'id': nextLineId++,
                'lot_id': false,
                'lot_name': line['lot_name'] ?? false,
                'quantity': line['quantity'] ?? 1.0,
                'location_id': [8, 'WH/Stock'],
                'product_uom_id': [1, 'Units'],
              });
            }
          }
        }
        return true;
      case 'stock.move.action_generate_lot_line_vals':
        final mode = args[1];
        final first = args[2] as String;
        final count = args[3] as int;
        final names = mode == 'import'
            ? (args[4] as String).split('\n')
            : [for (var i = 1; i <= count; i++) i == 1 ? first : '$first-$i'];
        return [
          for (final name in names)
            {
              'move_id': 77,
              'lot_name': name,
              'quantity': 1,
              'product_id': {'id': 12, 'display_name': 'Stool'},
              'location_id': {'id': 8, 'display_name': 'WH/Stock'},
              'location_dest_id': {'id': 15, 'display_name': 'Prod'},
            },
        ];
      case 'product.product.read':
        return [
          {
            'id': 12,
            'lot_sequence_id': [4, 'Cabinet lots'],
          },
        ];
      case 'ir.sequence.read':
        return [
          {'id': 4, 'number_next': 12},
        ];
      case 'ir.sequence.get_next_char':
        return 'CAB-0012';
      case 'ir.sequence.next_by_id':
        return 'CAB-0013';
    }
    throw StateError('Unexpected call: $key');
  }

  List<String> get methods => [
    for (final c in calls) '${c['model']}.${c['method']}',
  ];

  Iterable<Map<String, dynamic>> called(String key) =>
      calls.where((c) => '${c['model']}.${c['method']}' == key);
}

StockMove serialMove({
  bool canGenerate = false,
  bool canImport = false,
  List<int> lotIds = const [5],
  double quantity = 1,
}) => StockMove(
  id: 77,
  productId: const [12, '[D_0045_N] Stool (Navy)'],
  locationId: const [8, 'WH/Stock'],
  locationDestId: const [15, 'Virtual/Production'],
  toConsume: 3,
  quantity: quantity,
  picked: false,
  hasTracking: 'serial',
  lotIds: lotIds,
  canGenerateLots: canGenerate,
  canImportLots: canImport,
  companyId: const [1, 'My Company'],
);

void main() {
  late _FakeStock odoo;
  late ComponentLotService service;

  ComponentLotService serviceFor(int major) =>
      ComponentLotService(call: odoo.call, serverMajor: () async => major);

  setUp(() {
    odoo = _FakeStock();
    service = serviceFor(19);
  });

  Future<void> openLots(
    WidgetTester tester,
    StockMove move, {
    bool readOnly = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _testTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showComponentLotsDialog(
                context,
                move: move,
                moId: 46,
                readOnly: readOnly,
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
  }

  group('component lots dialog', () {
    testWidgets('is a white dialog listing the lines and the totals', (
      tester,
    ) async {
      await openLots(tester, serialMove());

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
        Colors.white,
      );
      expect(find.text('Serial Numbers'), findsOneWidget);
      expect(find.text('[D_0045_N] Stool (Navy)'), findsOneWidget);
      expect(find.text('SN-0005'), findsOneWidget);
      expect(find.text('To consume'), findsOneWidget);
      expect(find.text('Selected'), findsOneWidget);
      expect(find.text('Add from stock'), findsOneWidget);
    });

    testWidgets('adding from stock creates the line from the chosen quant', (
      tester,
    ) async {
      await openLots(tester, serialMove());

      await tester.tap(find.text('Add from stock'));
      await tester.pumpAndSettle();
      expect(find.text('Pick a serial number'), findsOneWidget);
      await tester.tap(find.text('SN-0006'));
      await tester.pumpAndSettle();

      final create = odoo.called('stock.move.line.create').single;
      expect((create['args'] as List).first, containsPair('quant_id', 901));
      // The list was re-read and now shows both serial numbers.
      expect(find.text('SN-0005'), findsOneWidget);
      expect(find.text('SN-0006'), findsOneWidget);
    });

    testWidgets(
      'a serial number that is already on the list cannot be picked again',
      (tester) async {
        await openLots(tester, serialMove());

        await tester.tap(find.text('Add from stock'));
        await tester.pumpAndSettle();
        expect(find.text('Already added'), findsOneWidget);
        await tester.tap(find.text('SN-0005').last);
        await tester.pumpAndSettle();

        expect(odoo.called('stock.move.line.create'), isEmpty);
        expect(find.text('Pick a serial number'), findsOneWidget);
      },
    );

    testWidgets('removing a line unlinks it', (tester) async {
      await openLots(tester, serialMove());

      await tester.tap(find.byTooltip('Remove'));
      await tester.pumpAndSettle();

      expect(odoo.called('stock.move.line.unlink'), hasLength(1));
      expect(find.text('SN-0005'), findsNothing);
      expect(
        find.textContaining('No lot/serial number selected yet'),
        findsOneWidget,
      );
    });

    testWidgets('a serial line shows its fixed quantity, not an input', (
      tester,
    ) async {
      await openLots(tester, serialMove());

      // Only the picker's search box would be a TextField; here there is none.
      expect(find.byType(TextField), findsNothing);
      expect(find.text('1'), findsWidgets);
      expect(find.textContaining('Units'), findsNothing);
    });

    testWidgets('a lot line has an editable quantity', (tester) async {
      odoo.lines.first['quantity'] = 2.0;
      final move = StockMove(
        id: 77,
        productId: const [12, 'Resin'],
        locationId: const [8, 'WH/Stock'],
        locationDestId: const [15, 'Prod'],
        toConsume: 5,
        quantity: 2,
        picked: false,
        hasTracking: 'lot',
        lotIds: const [5],
      );
      odoo.planned = 5;
      await openLots(tester, move);

      await tester.enterText(find.byType(TextField), '4');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      final write = odoo.called('stock.move.line.write').single;
      expect(write['args'], [
        [1],
        {'quantity': 4.0},
      ]);
    });

    testWidgets('an invalid quantity is refused without calling Odoo', (
      tester,
    ) async {
      odoo.lines.first['quantity'] = 2.0;
      final move = StockMove(
        id: 77,
        productId: const [12, 'Resin'],
        locationId: const [8, 'WH/Stock'],
        locationDestId: const [15, 'Prod'],
        toConsume: 5,
        quantity: 2,
        picked: false,
        hasTracking: 'lot',
        lotIds: const [5],
      );
      await openLots(tester, move);

      await tester.enterText(find.byType(TextField), '0');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(
        find.text('You can only enter positive quantities.'),
        findsOneWidget,
      );
      expect(odoo.called('stock.move.line.write'), isEmpty);
    });

    testWidgets('warns about a line that has no lot, the cause of the error', (
      tester,
    ) async {
      odoo.lines.add({
        'id': 2,
        'lot_id': false,
        'lot_name': false,
        'quantity': 1.0,
        'location_id': false,
        'product_uom_id': false,
      });
      await openLots(tester, serialMove());

      expect(find.text('No lot/serial number'), findsOneWidget);
      expect(
        find.textContaining(
          'Odoo needs one before this order can be marked as done',
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows Odoo\'s refusal inline and keeps the list', (
      tester,
    ) async {
      service = ComponentLotService(
        serverMajor: () async => 19,
        call: (payload) async {
          if (payload['method'] == 'create') {
            throw StateError('The lot is reserved elsewhere.');
          }
          return odoo.call(payload);
        },
      );
      await openLots(tester, serialMove());

      await tester.tap(find.text('Add from stock'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SN-0006'));
      await tester.pumpAndSettle();

      // `odooErrorMessage` turns a plain error into its text.
      expect(
        find.textContaining('The lot is reserved elsewhere.'),
        findsOneWidget,
      );
      expect(find.text('SN-0005'), findsOneWidget);
      expect(find.text('SN-0006'), findsNothing);
    });

    testWidgets('read-only shows the lines without any button', (tester) async {
      await openLots(tester, serialMove(), readOnly: true);

      expect(find.text('SN-0005'), findsOneWidget);
      expect(find.text('Add from stock'), findsNothing);
      expect(find.byTooltip('Remove'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets(
      'Generate and Import only appear when the operation type allows',
      (tester) async {
        await openLots(tester, serialMove());
        expect(find.text('Generate'), findsNothing);
        expect(find.text('Import'), findsNothing);
      },
    );
  });

  group('generate / import dialogs', () {
    testWidgets('Generate asks for the first serial and how many', (
      tester,
    ) async {
      await openLots(tester, serialMove(canGenerate: true, canImport: true));

      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();
      expect(find.text('Generate Serial numbers'), findsOneWidget);
      expect(find.text('First SN'), findsOneWidget);
      expect(find.text('Number of SN'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, '3'), '2');
      await tester.enterText(find.byType(TextField).first, 'GEN-1');
      await tester.tap(find.text('GENERATE'));
      await tester.pumpAndSettle();

      final generate = odoo
          .called('stock.move.action_generate_lot_line_vals')
          .single;
      final args = generate['args'] as List;
      expect(args.sublist(1), ['generate', 'GEN-1', 2, '']);
      // The returned line was added to the move.
      final write = odoo
          .called('stock.move.write')
          .firstWhere(
            (c) => ((c['args'] as List)[1] as Map).containsKey('move_line_ids'),
          );
      // Delete the one existing line, create the two generated ones.
      expect(
        (((write['args'] as List)[1] as Map)['move_line_ids'] as List).map(
          (c) => (c as List).first,
        ),
        [2, 0, 0],
      );
    });

    testWidgets('refuses a blank first serial number', (tester) async {
      await openLots(tester, serialMove(canGenerate: true));

      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GENERATE'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Please specify the first serial number you would like to use.',
        ),
        findsOneWidget,
      );
      expect(odoo.called('stock.move.action_generate_lot_line_vals'), isEmpty);
    });

    testWidgets('refuses more serial numbers than units to consume', (
      tester,
    ) async {
      await openLots(tester, serialMove(canGenerate: true));

      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'GEN-1');
      await tester.enterText(find.widgetWithText(TextField, '3'), '5000000');
      await tester.tap(find.text('GENERATE'));
      await tester.pumpAndSettle();

      expect(
        find.text('That is more serial numbers than the quantity to consume.'),
        findsOneWidget,
      );
      expect(odoo.called('stock.move.action_generate_lot_line_vals'), isEmpty);
    });

    testWidgets('Import sends the pasted list', (tester) async {
      await openLots(tester, serialMove(canImport: true));

      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(find.text('Import Serials'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'A1\nA2');
      await tester.tap(find.text('IMPORT'));
      await tester.pumpAndSettle();

      final args =
          odoo.called('stock.move.action_generate_lot_line_vals').single['args']
              as List;
      expect(args[1], 'import');
      expect(args[4], 'A1\nA2');
    });
  });

  group('Components table', () {
    late _RecordingBloc bloc;

    Future<void> pumpTable(
      WidgetTester tester,
      List<StockMove> moves, {
      bool isDraft = false,
      bool isDone = false,
    }) async {
      bloc = _RecordingBloc(_MockForms(), _MockSettings());
      addTearDown(bloc.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: Scaffold(
            body: BlocProvider<MoFormBloc>.value(
              value: bloc,
              child: SizedBox(
                height: 700,
                child: ProductTableWidget(
                  moveProducts: moves,
                  isDraft: isDraft,
                  isDone: isDone,
                  isCancel: false,
                  products: const [],
                  onProductTapped: (_, _) {},
                  onAddProductLine: () {},
                  onConsumeUpdated: (_, _) {},
                  serverMajorVersion: 19,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final plain = StockMove(
      id: 6,
      productId: const [20, 'Screw'],
      toConsume: 4,
      quantity: 4,
      picked: false,
    );

    testWidgets(
      'a Lot/Serial column shows how many lots each tracked line has',
      (tester) async {
        await pumpTable(tester, [serialMove(), plain]);

        expect(
          find.text('Lot/Serial'),
          findsOneWidget,
          reason: 'column header',
        );
        expect(find.text('1 selected'), findsOneWidget);
        expect(find.text('Screw'), findsOneWidget);
        // The untracked row has nothing to pick: a dash, not a tag.
        expect(find.text('-'), findsOneWidget);
      },
    );

    testWidgets('the product name stays on its own, without a tag under it', (
      tester,
    ) async {
      await pumpTable(tester, [serialMove()]);

      final name = find.text('[D_0045_N] Stool (Navy)');
      final tag = find.text('1 selected');
      final nameBox = tester.getRect(name);
      final tagBox = tester.getRect(tag);
      expect(tagBox.left, greaterThan(nameBox.right - 1), reason: 'own column');
    });

    testWidgets('a tracked component with nothing selected invites a pick', (
      tester,
    ) async {
      await pumpTable(tester, [serialMove(lotIds: const [], quantity: 0)]);

      expect(find.text('Select'), findsOneWidget);
    });

    testWidgets('no tracked component, no Lot/Serial column', (tester) async {
      await pumpTable(tester, [plain]);

      expect(find.text('Lot/Serial'), findsNothing);
    });

    testWidgets('a draft order has no lots to show yet', (tester) async {
      await pumpTable(tester, [serialMove()], isDraft: true);

      expect(find.text('Lot/Serial'), findsNothing);
      expect(find.textContaining('selected'), findsNothing);
    });

    testWidgets('tapping the tag opens the lot/serial numbers', (tester) async {
      await pumpTable(tester, [serialMove()]);

      await tester.tap(find.text('1 selected'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Serial Numbers'), findsOneWidget);
    });
  });

  group('Edit product line dialog', () {
    Future<void> openEdit(
      WidgetTester tester,
      StockMove move, {
      VoidCallback? onManageLots,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => EditProductLineDialog(
                    product: move,
                    index: 0,
                    products: [Product(id: 12, name: 'Stool')],
                    isDraft: false,
                    onSave: (_, _, _, _) async => null,
                    onDelete: () async => null,
                    onManageLots: onManageLots,
                  ),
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

    testWidgets('a tracked component has no typed Quantity, but its lots', (
      tester,
    ) async {
      var opened = 0;
      await openEdit(tester, serialMove(), onManageLots: () => opened++);

      expect(find.text('Quantity'), findsNothing);
      expect(find.text('Serial Numbers'), findsOneWidget);
      expect(find.textContaining('1 selected'), findsOneWidget);
      expect(
        find.textContaining('consumed quantity follows the lot/serial numbers'),
        findsOneWidget,
      );

      await tester.ensureVisible(find.text('Manage lot/serial numbers'));
      await tester.tap(find.text('Manage lot/serial numbers'));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'edit dialog closed',
      );
    });

    testWidgets('an untracked component keeps its Quantity field', (
      tester,
    ) async {
      await openEdit(
        tester,
        StockMove(
          id: 6,
          productId: const [20, 'Screw'],
          toConsume: 4,
          quantity: 4,
          picked: false,
        ),
      );

      expect(find.text('Quantity'), findsWidgets);
      expect(find.text('Manage lot/serial numbers'), findsNothing);
    });
  });

  group('Generate replaces lines like Odoo (Keep current lines)', () {
    /// The state from the bug report: 10 units to consume, reserved from stock
    /// that has no serial numbers, so every line is blank.
    void blankReservedLines(int n) {
      odoo.lines
        ..clear()
        ..addAll([
          for (var i = 1; i <= n; i++)
            {
              'id': i,
              'lot_id': false,
              'lot_name': false,
              'quantity': 1.0,
              'location_id': [8, 'WH/Stock'],
              'product_uom_id': [1, 'Units'],
            },
        ]);
      odoo.planned = n.toDouble();
    }

    StockMove cabinet() => StockMove(
      id: 77,
      productId: const [12, '[E-COM11] Cabinet with Doors'],
      locationId: const [8, 'WH/Stock'],
      locationDestId: const [15, 'Virtual/Production'],
      toConsume: 10,
      quantity: 10,
      picked: false,
      hasTracking: 'serial',
      canGenerateLots: true,
      canImportLots: true,
      companyId: const [1, 'My Company'],
    );

    Future<void> generate(WidgetTester tester, {bool keep = false}) async {
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'CAB-0001');
      if (keep) {
        await tester.tap(find.text('Keep current lines'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('GENERATE'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Keep current lines is off by default and says what that means',
      (tester) async {
        blankReservedLines(2);
        await openLots(tester, cabinet());

        await tester.tap(find.text('Generate'));
        await tester.pumpAndSettle();

        final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
        expect(checkbox.value, isFalse);
        expect(find.text('Keep current lines'), findsOneWidget);
        expect(
          find.text('The current lines are replaced by the new ones.'),
          findsOneWidget,
        );

        await tester.tap(find.text('Keep current lines'));
        await tester.pumpAndSettle();
        expect(
          find.text('The new lines are added to the current ones.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('the blank reserved lines are replaced, not added to', (
      tester,
    ) async {
      blankReservedLines(10);
      await openLots(tester, cabinet());
      expect(find.text('No lot/serial number'), findsWidgets);

      await generate(tester);

      // Exactly the 10 generated serial numbers, and not one blank line left.
      expect(odoo.lines, hasLength(10));
      expect(odoo.lines.every((l) => l['lot_name'] != false), isTrue);
      expect(find.text('No lot/serial number'), findsNothing);
      expect(find.text('CAB-0001'), findsOneWidget);
    });

    testWidgets('pressing Generate again does not add more lines', (
      tester,
    ) async {
      blankReservedLines(10);
      await openLots(tester, cabinet());

      await generate(tester);
      await generate(tester);
      await generate(tester);

      expect(
        odoo.lines,
        hasLength(10),
        reason: 'was 19+ before: lines piled up',
      );
    });

    testWidgets('Keep current lines adds to what is there', (tester) async {
      blankReservedLines(2);
      odoo.planned = 10;
      await openLots(tester, cabinet());

      await generate(tester, keep: true);

      expect(odoo.lines, hasLength(12));
    });

    testWidgets('the action buttons sit above a long list of lines', (
      tester,
    ) async {
      blankReservedLines(19);
      await openLots(tester, cabinet());

      final addButton = tester.getTopLeft(find.text('Add from stock'));
      final firstLine = tester.getTopLeft(
        find.text('No lot/serial number').first,
      );
      expect(addButton.dy, lessThan(firstLine.dy));
      // And it is on screen without scrolling.
      expect(addButton.dy, lessThan(tester.view.physicalSize.height));
    });
  });

  group('first serial number per Odoo version', () {
    StockMove tracked() => StockMove(
      id: 77,
      productId: const [12, 'Cabinet'],
      locationId: const [8, 'WH/Stock'],
      locationDestId: const [15, 'Virtual/Production'],
      toConsume: 3,
      quantity: 3,
      picked: false,
      hasTracking: 'serial',
      canGenerateLots: true,
    );

    testWidgets('19 has a New button that fetches the next number', (
      tester,
    ) async {
      service = serviceFor(19);
      await openLots(tester, tracked());

      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();
      expect(find.text('New'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'CAB-0013'), findsNothing);

      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'CAB-0013'), findsOneWidget);
      expect(odoo.methods, contains('ir.sequence.next_by_id'));
    });

    testWidgets('20 fills the first serial number in when the window opens', (
      tester,
    ) async {
      service = serviceFor(20);
      await openLots(tester, tracked());

      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'CAB-0012'), findsOneWidget);
      expect(find.text('New'), findsNothing);
      // A preview only: the sequence was not advanced.
      expect(odoo.methods, isNot(contains('ir.sequence.next_by_id')));
    });

    for (final major in [17, 18]) {
      testWidgets('$major has neither New nor a suggestion', (tester) async {
        service = serviceFor(major);
        await openLots(tester, tracked());

        await tester.tap(find.text('Generate'));
        await tester.pumpAndSettle();

        expect(find.text('New'), findsNothing);
        expect(find.widgetWithText(TextField, 'CAB-0012'), findsNothing);
        expect(odoo.methods, isNot(contains('product.product.read')));
      });
    }
  });
}
