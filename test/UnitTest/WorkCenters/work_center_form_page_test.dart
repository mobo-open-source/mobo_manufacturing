import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_shimmer.dart';
import 'package:mobo_manufacturing_app/WorkCenters/pages/work_center_form_page.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';

import '../BoM/bom_fixtures.dart';
import '../BoM/bom_harness.dart';
import 'work_center_fixtures.dart';

class _Holder {
  Object? value = 'not popped';
}

/// Creating and editing a work center, on every Odoo version.
void main() {
  late FakeOdoo odoo;
  late int serverNumber;

  setUp(() {
    WorkCenterService.clearCache();
    odoo = FakeOdoo();
    serverNumber = DateTime.now().microsecondsSinceEpoch;
  });

  WorkCenterService service({bool multi = false}) => workCenterServiceFor(
    odoo,
    server: 'form-$serverNumber',
    multiCompany: multi,
  );

  Future<_Holder> openForm(
    WidgetTester tester, {
    int? workCenterId,
    bool multi = false,
  }) async {
    usePhoneScreen(tester, height: 9000);
    final result = _Holder();
    final svc = service(multi: multi);

    await tester.pumpWidget(
      bomApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result.value = await Navigator.of(context)
                      .push<WorkCenterSaveResult>(
                        MaterialPageRoute(
                          builder: (_) => WorkCenterFormPage(
                            workCenterId: workCenterId,
                            service: svc,
                          ),
                        ),
                      );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await settle(tester);
    return result;
  }

  void installCreate(OdooVersion version) {
    installWorkCenterSchema(odoo, version);
    odoo.on(
      'mrp.workcenter.default_get',
      (_) => {
        'resource_calendar_id': 2,
        'time_efficiency': 100.0,
        'oee_target': 90.0,
        'default_capacity': 1.0,
      },
    );
    odoo.on(
      'resource.calendar.read',
      (_) => [
        {'id': 2, 'display_name': 'Standard 40 hours/week'},
      ],
    );
    odoo.on(
      'resource.calendar.name_search',
      (_) => [
        [2, 'Standard 40 hours/week'],
        [3, 'Night shift'],
      ],
    );
    odoo.on(
      'mrp.workcenter.tag.search_read',
      (_) => [
        {'id': 3, 'name': 'Heavy', 'color': 2},
      ],
    );
    odoo.on('mrp.workcenter.name_search', (_) => <dynamic>[]);
    odoo.on('mrp.workcenter.create', (_) => 31);
    odoo.on(
      'product.product.name_search',
      (_) => [
        [21, 'Table'],
      ],
    );
    odoo.on(
      'product.product.read',
      (_) => [
        {
          'id': 21,
          'uom_id': [1, 'Units'],
          'product_tmpl_id': [20, 'Table'],
        },
      ],
    );
  }

  Finder field(String key) => find.byKey(ValueKey(key));
  Finder saveButton() => find.byKey(const ValueKey('saveWorkCenter'));
  bool saveEnabled(WidgetTester tester) =>
      tester.widget<ElevatedButton>(saveButton()).onPressed != null;

  String textOf(WidgetTester tester, String key) => tester
      .widget<EditableText>(
        find.descendant(of: field(key), matching: find.byType(EditableText)),
      )
      .controller
      .text;

  group('create', () {
    testWidgets(
      'shows blocks, then Odoo\'s own defaults in a form that cannot be saved yet',
      (tester) async {
        installCreate(OdooVersion.v18);
        final pending = Pending<dynamic>();
        odoo.on('mrp.workcenter.default_get', (_) => pending.future);

        usePhoneScreen(tester, height: 9000);
        await tester.pumpWidget(
          bomApp(home: WorkCenterFormPage(service: service())),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(BomFormShimmer), findsOneWidget);

        pending.complete({
          'resource_calendar_id': 2,
          'time_efficiency': 100.0,
          'oee_target': 90.0,
        });
        await settle(tester);

        expect(find.byType(BomFormShimmer), findsNothing);
        expect(find.text('New Work Center'), findsOneWidget);
        expect(find.text('Standard 40 hours/week'), findsOneWidget);
        expect(textOf(tester, 'workCenterEfficiency'), '100');
        expect(textOf(tester, 'workCenterOeeTarget'), '90');
        expect(saveEnabled(tester), isFalse);
      },
    );

    for (final version in OdooVersion.values) {
      testWidgets('${version.name}: shows the fields the server has', (
        tester,
      ) async {
        installCreate(version);

        await openForm(tester);

        final old = version == OdooVersion.v17 || version == OdooVersion.v18;
        expect(
          field('workCenterCapacity'),
          old ? findsOneWidget : findsNothing,
        );
        expect(
          field('workCenterBarcode'),
          version == OdooVersion.v20 ? findsOneWidget : findsNothing,
        );
        expect(find.textContaining('Product Capacities'), findsOneWidget);
        expect(field('workCenterName'), findsOneWidget);
        expect(field('workCenterCode'), findsOneWidget);
      });
    }

    testWidgets('a name is all it takes, and then it is created', (
      tester,
    ) async {
      installCreate(OdooVersion.v19);
      final result = await openForm(tester);

      await tester.enterText(field('workCenterName'), '  Assembly  ');
      await tester.pump();
      expect(saveEnabled(tester), isTrue);

      await tester.tap(saveButton());
      await settle(tester);

      final values = odoo.argsOf('mrp.workcenter.create').first as Map;
      expect(values['name'], 'Assembly');
      expect(values['resource_calendar_id'], 2);
      expect(values['time_efficiency'], 100.0);
      expect(values.containsKey('default_capacity'), isFalse);
      final saved = result.value;
      expect(saved, isA<WorkCenterSaveResult>());
      expect((saved as WorkCenterSaveResult).id, 31);
      expect(saved.created, isTrue);
    });

    testWidgets('Odoo 17 and 18 send the capacity of the work center', (
      tester,
    ) async {
      installCreate(OdooVersion.v17);
      await openForm(tester);

      await tester.enterText(field('workCenterName'), 'Press');
      await tester.enterText(field('workCenterCapacity'), '3,5');
      await tester.pump();
      await tester.tap(saveButton());
      await settle(tester);

      expect(
        (odoo.argsOf('mrp.workcenter.create').first as Map)['default_capacity'],
        3.5,
      );
    });

    testWidgets('a time efficiency of zero cannot be saved, and says why', (
      tester,
    ) async {
      installCreate(OdooVersion.v18);
      await openForm(tester);
      await tester.enterText(field('workCenterName'), 'Press');
      await tester.pump();
      expect(saveEnabled(tester), isTrue);

      await tester.enterText(field('workCenterEfficiency'), '0');
      await tester.pump();

      expect(saveEnabled(tester), isFalse);
      expect(
        find.text('The time efficiency must be above 0%.'),
        findsOneWidget,
      );
    });

    testWidgets('a capacity of zero cannot be saved on Odoo 17 and 18', (
      tester,
    ) async {
      installCreate(OdooVersion.v18);
      await openForm(tester);
      await tester.enterText(field('workCenterName'), 'Press');
      await tester.enterText(field('workCenterCapacity'), '0');
      await tester.pump();

      expect(saveEnabled(tester), isFalse);
      expect(
        find.text('The capacity must be strictly positive.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'working hours are required: without Odoo\'s default they are chosen',
      (tester) async {
        installCreate(OdooVersion.v19);
        odoo.on('mrp.workcenter.default_get', (_) => <String, dynamic>{});
        await openForm(tester);

        await tester.enterText(field('workCenterName'), 'Press');
        await tester.pump();
        expect(saveEnabled(tester), isFalse);

        await tester.tap(find.text('Select working hours'));
        await settle(tester);
        await tester.tap(find.text('Night shift').last);
        await settle(tester);

        expect(saveEnabled(tester), isTrue);
        await tester.tap(saveButton());
        await settle(tester);
        expect(
          (odoo.argsOf('mrp.workcenter.create').first
              as Map)['resource_calendar_id'],
          3,
        );
      },
    );

    testWidgets('tags are picked from the server\'s', (tester) async {
      installCreate(OdooVersion.v19);
      await openForm(tester);
      await tester.enterText(field('workCenterName'), 'Press');

      await tester.tap(find.text('Select tags'));
      await settle(tester);
      await tester.tap(find.text('Heavy').last);
      await tester.pump();
      await tester.tap(find.text('Done'));
      await settle(tester);
      await tester.tap(saveButton());
      await settle(tester);

      expect((odoo.argsOf('mrp.workcenter.create').first as Map)['tag_ids'], [
        [
          6,
          0,
          [3],
        ],
      ]);
    });

    testWidgets('the company is chosen only where there are several', (
      tester,
    ) async {
      installCreate(OdooVersion.v19);
      odoo.on(
        'res.company.name_search',
        (_) => [
          [1, 'My Company'],
        ],
      );
      await openForm(tester, multi: true);

      expect(field('workCenterCompany'), findsOneWidget);
      expect(find.text('My Company'), findsOneWidget);
    });

    testWidgets('a failed save keeps what was typed and can be repeated', (
      tester,
    ) async {
      installCreate(OdooVersion.v19);
      var refused = true;
      odoo.on('mrp.workcenter.create', (_) {
        if (refused) throw StateError('The code must be unique');
        return 31;
      });
      final result = await openForm(tester);
      await tester.enterText(field('workCenterName'), 'Press');
      await tester.pump();

      await tester.tap(saveButton());
      await settle(tester);

      expect(find.text('New Work Center'), findsOneWidget);
      expect(textOf(tester, 'workCenterName'), 'Press');
      expect(result.value, 'not popped');

      refused = false;
      await tester.tap(saveButton());
      await settle(tester);

      expect(result.value, isA<WorkCenterSaveResult>());
    });
  });

  group('product capacities', () {
    Future<void> openDialog(WidgetTester tester) async {
      await tester.ensureVisible(field('addCapacity'));
      await tester.pump();
      await tester.tap(field('addCapacity'));
      await settle(tester);
    }

    Finder inDialog(Finder finder) =>
        find.descendant(of: find.byType(AlertDialog), matching: finder);

    testWidgets('no field of the dialog has an icon in it', (tester) async {
      installCreate(OdooVersion.v18);
      await openForm(tester);
      await openDialog(tester);

      // The title of the dialog (the empty state's button has the same words).
      expect(inDialog(find.text('Add Capacity')), findsOneWidget);
      for (final textField in tester.widgetList<TextField>(
        inDialog(find.byType(TextField)),
      )) {
        expect(textField.decoration?.prefixIcon, isNull);
      }
      expect(inDialog(find.byIcon(Icons.inventory_2)), findsNothing);
      expect(inDialog(find.byIcon(Icons.format_list_numbered)), findsNothing);
      expect(
        inDialog(find.byIcon(HugeIcons.strokeRoundedTimer02)),
        findsNothing,
      );
    });

    testWidgets('with no rows there is an empty state, not a table', (
      tester,
    ) async {
      installCreate(OdooVersion.v18);
      await openForm(tester);
      await tester.ensureVisible(field('addCapacity'));

      expect(find.text('No specific capacity'), findsOneWidget);
      expect(find.byType(DataTable), findsNothing);
      expect(field('addCapacity'), findsOneWidget);
      expect(find.text('Add Capacity'), findsOneWidget);
    });

    testWidgets('rows are a table, and Add moves up to its heading', (
      tester,
    ) async {
      installCreate(OdooVersion.v19);
      await openForm(tester);
      await openDialog(tester);
      await tester.enterText(inDialog(find.byType(TextField)).first, '8');
      await tester.pump();
      await tester.tap(find.text('Add'));
      await settle(tester);

      final table = find.byType(DataTable);
      expect(table, findsOneWidget);
      for (final heading in [
        'Product',
        'Capacity',
        'Unit',
        'Setup',
        'Cleanup',
      ]) {
        expect(
          find.descendant(of: table, matching: find.text(heading)),
          findsOneWidget,
          reason: heading,
        );
      }
      expect(find.text('No specific capacity'), findsNothing);
      // Still one Add button, now beside the title, so another row can follow.
      expect(field('addCapacity'), findsOneWidget);
      expect(find.text('Add Capacity'), findsNothing);
    });

    testWidgets('up to Odoo 18 a capacity needs a product', (tester) async {
      installCreate(OdooVersion.v18);
      await openForm(tester);
      await openDialog(tester);

      expect(find.text('Select product'), findsOneWidget);
      expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Add'))
            .onPressed,
        isNull,
      );
    });

    testWidgets('from Odoo 19 it holds for all products, and is added', (
      tester,
    ) async {
      installCreate(OdooVersion.v19);
      await openForm(tester);
      await tester.enterText(field('workCenterName'), 'Press');
      await openDialog(tester);

      expect(find.text('All Products'), findsOneWidget);
      await tester.enterText(inDialog(find.byType(TextField)).first, '8');
      await tester.pump();
      await tester.tap(find.text('Add'));
      await settle(tester);

      expect(find.text('All Products'), findsOneWidget);
      await tester.tap(saveButton());
      await settle(tester);

      expect(
        (odoo.argsOf('mrp.workcenter.create').first as Map)['capacity_ids'],
        [
          [
            0,
            0,
            {
              'product_id': false,
              'capacity': 8.0,
              'time_start': 0.0,
              'time_stop': 0.0,
            },
          ],
        ],
      );
    });

    testWidgets('a product brings its unit, and the row is editable', (
      tester,
    ) async {
      installCreate(OdooVersion.v18);
      await openForm(tester);
      await tester.enterText(field('workCenterName'), 'Press');
      await openDialog(tester);

      await tester.tap(find.text('Select product'));
      await settle(tester);
      await tester.tap(find.text('Table').last);
      await settle(tester);
      expect(find.text('Pieces at once, in Units'), findsOneWidget);
      await tester.tap(find.text('Add'));
      await settle(tester);

      expect(find.text('Table'), findsOneWidget);
      expect(find.text('1.00'), findsOneWidget);
      expect(find.text('Units'), findsOneWidget);

      // Opening the row offers Delete.
      await tester.tap(field('capacityRow-0'));
      await settle(tester);
      expect(find.text('Edit Capacity'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Table'), findsNothing);
    });
  });

  group('edit', () {
    setUp(() {
      installWorkCenter(odoo, OdooVersion.v18);
      odoo.on('mrp.workcenter.write', (_) => true);
      odoo.on(
        'mrp.workcenter.tag.search_read',
        (_) => [
          {'id': 3, 'name': 'Heavy', 'color': 2},
        ],
      );
      odoo.on('mrp.workcenter.name_search', (_) => <dynamic>[]);
    });

    testWidgets('opens with the record, and cannot be saved until it changes', (
      tester,
    ) async {
      await openForm(tester, workCenterId: 7);

      expect(find.text('Edit Work Center'), findsOneWidget);
      expect(textOf(tester, 'workCenterName'), 'Assembly Line');
      expect(textOf(tester, 'workCenterCode'), 'AL-1');
      expect(textOf(tester, 'workCenterEfficiency'), '85');
      expect(textOf(tester, 'workCenterCapacity'), '2');
      expect(textOf(tester, 'workCenterCost'), '42.5');
      expect(textOf(tester, 'workCenterNote'), 'Main line\nSecond shift only');
      expect(find.text('Standard 40 hours/week'), findsOneWidget);
      expect(find.text('Table'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
    });

    testWidgets('saves only what was changed', (tester) async {
      final result = await openForm(tester, workCenterId: 7);

      await tester.enterText(field('workCenterName'), 'Assembly Line 2');
      await tester.pump();
      expect(saveEnabled(tester), isTrue);
      await tester.tap(saveButton());
      await settle(tester);

      expect(odoo.argsOf('mrp.workcenter.write'), [
        [7],
        {'name': 'Assembly Line 2'},
      ]);
      final saved = result.value as WorkCenterSaveResult;
      expect(saved.id, 7);
      expect(saved.created, isFalse);
    });

    testWidgets('changing back to what it was is not a change', (tester) async {
      await openForm(tester, workCenterId: 7);

      await tester.enterText(field('workCenterName'), 'Other');
      await tester.pump();
      await tester.enterText(field('workCenterName'), 'Assembly Line');
      await tester.pump();

      expect(saveEnabled(tester), isFalse);
    });

    testWidgets('one that is gone says so', (tester) async {
      odoo.on('mrp.workcenter.search_read', (_) => <dynamic>[]);

      await openForm(tester, workCenterId: 7);

      expect(find.textContaining('could not be found'), findsOneWidget);
    });

    testWidgets('a work center cannot be its own alternative', (tester) async {
      odoo.on(
        'mrp.workcenter.read',
        (_) => [
          {'id': 7, 'display_name': 'Assembly Line'},
        ],
      );
      odoo.on(
        'mrp.workcenter.search_read',
        (_) => [
          wcDetailRow(OdooVersion.v18, alternatives: [7]),
        ],
      );
      await openForm(tester, workCenterId: 7);
      await tester.enterText(field('workCenterCode'), 'X');
      await tester.pump();

      expect(saveEnabled(tester), isFalse);
    });
  });

  group('leaving', () {
    testWidgets('an untouched form closes without asking', (tester) async {
      installCreate(OdooVersion.v19);
      final result = await openForm(tester);

      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await settle(tester);

      expect(find.text('Discard Changes?'), findsNothing);
      expect(result.value, isNull);
    });

    testWidgets('a changed form asks before it is thrown away', (tester) async {
      installCreate(OdooVersion.v19);
      final result = await openForm(tester);
      await tester.enterText(field('workCenterName'), 'Press');
      await tester.pump();

      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await settle(tester);
      expect(find.text('Discard Changes?'), findsOneWidget);

      await tester.tap(find.text('Keep Editing'));
      await settle(tester);
      expect(find.text('New Work Center'), findsOneWidget);
      expect(result.value, 'not popped');

      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await settle(tester);
      await tester.tap(find.text('Discard'));
      await settle(tester);
      expect(result.value, isNull);
      expect(odoo.callsTo('mrp.workcenter.create'), isEmpty);
    });
  });

  group('failing to load', () {
    testWidgets('says why, and Retry loads it again', (tester) async {
      installCreate(OdooVersion.v19);
      var broken = true;
      odoo.on('mrp.workcenter.fields_get', (_) {
        if (broken) throw NoInternetException('No internet connection.');
        return workCenterFieldsFor(OdooVersion.v19);
      });

      await openForm(tester);
      expect(find.textContaining('No internet connection'), findsOneWidget);

      broken = false;
      await tester.tap(find.text('Retry'));
      await settle(tester);

      expect(find.text('New Work Center'), findsOneWidget);
      expect(field('workCenterName'), findsOneWidget);
    });
  });
}
