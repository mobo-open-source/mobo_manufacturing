import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/BoM/pages/bom_form_page.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_sections.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_shimmer.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';
import 'package:mobo_manufacturing_app/shared/widgets/mobo/mobo_checkbox.dart';
import 'package:mobo_manufacturing_app/shared/widgets/mobo/mobo_theme.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

import 'bom_fixtures.dart';
import 'bom_harness.dart';

/// Creating and editing a bill of materials: the fields each Odoo version
/// has, the rules Odoo enforces, and what happens when saving goes wrong.
void main() {
  late FakeOdoo odoo;
  late int serverNumber;

  const manager = {
    'mrp.group_mrp_manager',
    'mrp.group_mrp_routings',
    'mrp.group_mrp_byproducts',
  };

  setUp(() {
    BomService.clearCache();
    odoo = FakeOdoo();
    serverNumber = DateTime.now().microsecondsSinceEpoch;
  });

  BomService service(
    Set<String> groups, {
    Future<void> Function()? ensureOnline,
  }) => serviceFor(
    odoo,
    server: 'form-$serverNumber',
    groups: groups,
    ensureOnline: ensureOnline,
  );

  /// Opens the form from a button, so that what it pops with can be read.
  Future<ValueNotifier<Object?>> openForm(
    WidgetTester tester, {
    int? bomId,
    Set<String> groups = manager,
    BomService? custom,
  }) async {
    // Tall, because the form is a lazy list and only builds what is on screen.
    usePhoneScreen(tester, height: 6000);
    final result = ValueNotifier<Object?>('not popped');
    final svc = custom ?? service(groups);

    await tester.pumpWidget(
      bomApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result.value = await Navigator.of(context)
                      .push<BomSaveResult>(
                        MaterialPageRoute(
                          builder: (_) =>
                              BomFormPage(bomId: bomId, service: svc),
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

  Finder saveButton() => find.descendant(
    of: find.byKey(const ValueKey('saveBom')),
    matching: find.byType(ElevatedButton),
  );

  /// Switches to a tab of the Components / Operations / By-products card.
  Future<void> openTab(WidgetTester tester, String label) async {
    // A third pill may be past the edge of the (sideways scrolling) pill row.
    await tester.ensureVisible(find.text(label));
    await tester.pump();
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  /// A text inside the open dialog — not the form's own behind it.
  Finder inDialog(String text) =>
      find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

  /// The text fields of the open dialog — not the form's own behind it.
  Finder dialogFields() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );

  bool saveEnabled(WidgetTester tester) =>
      tester.widget<ElevatedButton>(saveButton()).onPressed != null;

  /// Picks [name] in the finished product field.
  Future<void> pickProduct(WidgetTester tester, String name) async {
    await tester.tap(find.text('Select the product to make'));
    await settle(tester);
    await tester.tap(find.text(name).last);
    await settle(tester);
  }

  void installCreate({OdooVersion version = OdooVersion.v18}) {
    installSchema(odoo, version);
    installPickers(odoo);
    odoo.on('mrp.bom.create', (_) => 42);
  }

  group('create', () {
    testWidgets('shows a skeleton, then an empty form that cannot be saved', (
      tester,
    ) async {
      installCreate();
      final pending = Pending<dynamic>();
      odoo.on('mrp.bom.fields_get', (_) => pending.future);

      usePhoneScreen(tester);
      await tester.pumpWidget(
        bomApp(home: BomFormPage(service: service(manager))),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(BomFormShimmer), findsOneWidget);

      pending.complete(fieldsGetFor(OdooVersion.v18)['mrp.bom']);
      await settle(tester);

      expect(find.byType(BomFormShimmer), findsNothing);
      expect(find.text('New Bill of Materials'), findsOneWidget);
      expect(find.text('Select the product to make'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
    });

    testWidgets('picking a product takes its unit and enables saving', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);

      await pickProduct(tester, 'Table');

      expect(find.text('Table'), findsOneWidget);
      expect(find.text('Units'), findsOneWidget);
      expect(saveEnabled(tester), isTrue);
    });

    for (final version in [
      OdooVersion.v17,
      OdooVersion.v18,
      OdooVersion.v19,
      OdooVersion.v20,
    ]) {
      testWidgets(
        'creates on Odoo ${version.name} with that version\'s fields',
        (tester) async {
          installCreate(version: version);
          final result = await openForm(tester);

          await pickProduct(tester, 'Table');
          await tester.tap(saveButton());
          await settle(tester);

          final values = odoo.argsOf('mrp.bom.create').single as Map;
          final unit = version == OdooVersion.v20 ? 'uom_id' : 'product_uom_id';
          final other = version == OdooVersion.v20
              ? 'product_uom_id'
              : 'uom_id';

          expect(values['product_tmpl_id'], 10);
          expect(values['product_qty'], 1.0);
          expect(values['type'], 'normal');
          expect(values['company_id'], 1);
          expect(values[unit], 1);
          expect(values.containsKey(other), isFalse);
          // Odoo 20 dropped the consumption setting.
          expect(values.containsKey('consumption'), version != OdooVersion.v20);

          final saved = result.value as BomSaveResult;
          expect(saved.id, 42);
          expect(saved.created, isTrue);
        },
      );
    }

    testWidgets('adds a component and a by-product through their dialogs', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');

      // An empty tab offers its own button, like the manufacturing order's.
      expect(find.text('No components yet'), findsOneWidget);
      await tester.tap(find.text('Add Component'));
      await settle(tester);
      expect(inDialog('Add Component'), findsOneWidget);
      // ADD is disabled until a product is chosen.
      expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Add'))
            .onPressed,
        isNull,
      );

      await tester.tap(find.text('Select product'));
      await settle(tester);
      await tester.tap(find.text('Wood').last);
      await settle(tester);
      await tester.enterText(dialogFields().first, '3,5');
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await settle(tester);

      // The component is a row of the table now, and the heading offers Add.
      expect(find.text('Wood'), findsOneWidget);
      expect(find.text('3.50'), findsOneWidget);
      expect(find.text('No components yet'), findsNothing);
      expect(find.text('Add'), findsOneWidget);

      // By-product, from its own tab.
      await openTab(tester, 'By-products');
      await tester.tap(find.text('Add By-product'));
      await settle(tester);
      await tester.tap(find.text('Select product'));
      await settle(tester);
      await tester.tap(find.text('Wood').last);
      await settle(tester);
      await tester.enterText(dialogFields().last, '12,5');
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await settle(tester);
      expect(find.text('12.50'), findsOneWidget);

      await tester.tap(saveButton());
      await settle(tester);

      final values = odoo.argsOf('mrp.bom.create').single as Map;
      final line = ((values['bom_line_ids'] as List).single as List)[2] as Map;
      expect(line['product_id'], 21);
      expect(line['product_qty'], 3.5);
      expect(line['product_uom_id'], 1);
      expect(line['sequence'], 1);
      final byproduct =
          ((values['byproduct_ids'] as List).single as List)[2] as Map;
      expect(byproduct['product_id'], 21);
      expect(byproduct['cost_share'], 12.5);
    });

    testWidgets('the finished product is not offered as its own component', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(find.text('Add Component'));
      await settle(tester);
      await tester.tap(find.text('Select product'));
      await settle(tester);

      // Odoo would reject it as a cycle; the search leaves it out.
      final domain =
          odoo.callsTo('product.product.name_search').last['args'] as List;
      expect(domain[1], contains(equals(['product_tmpl_id', '!=', 10])));
    });

    testWidgets('a kit has no by-products or production settings', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');

      expect(find.text('By-products'), findsOneWidget);
      expect(find.text('Miscellaneous'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('bomType-phantom')));
      await settle(tester);

      expect(find.text('By-products'), findsNothing);
      // The production settings go with the by-products; what a kit still has
      // (the operation dependencies) stays in Miscellaneous, as in Odoo.
      expect(find.text('Manufacturing Lead Time (days)'), findsNothing);
      expect(find.text('Manufacturing Readiness'), findsNothing);
      expect(
        find.textContaining('exploded into its components'),
        findsOneWidget,
      );

      await tester.tap(saveButton());
      await settle(tester);
      final values = odoo.argsOf('mrp.bom.create').single as Map;
      expect(values['type'], 'phantom');
      expect(values.containsKey('ready_to_produce'), isFalse);
    });
  });

  group('what each version and user sees', () {
    testWidgets('consumption is offered on 18 and not on 20', (tester) async {
      installCreate(version: OdooVersion.v18);
      await openForm(tester);
      await tester.scrollUntilVisible(
        find.text('Miscellaneous'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Flexible Consumption'), findsOneWidget);
      // Odoo's own default, shown so the choice is visible.
      expect(find.text('Allowed with warning'), findsOneWidget);
    });

    testWidgets('consumption is not offered on 20', (tester) async {
      installCreate(version: OdooVersion.v20);
      await openForm(tester);
      await tester.scrollUntilVisible(
        find.text('Miscellaneous'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Flexible Consumption'), findsNothing);
    });

    // Odoo hides these tabs and fields until the setting is on.
    testWidgets('settings that are off hide their tabs', (tester) async {
      installCreate();
      await openForm(tester, groups: {'mrp.group_mrp_manager'});

      // Only the Components tab: the other two are behind settings.
      expect(find.byType(BomTabsCard), findsOneWidget);
      expect(find.text('Operations'), findsNothing);
      expect(find.text('By-products'), findsNothing);
    });

    testWidgets('multi-company users choose the company', (tester) async {
      installCreate();
      await openForm(tester, groups: {...manager, 'base.group_multi_company'});

      expect(find.byKey(const ValueKey('bomCompany')), findsOneWidget);
      expect(find.text('My Company'), findsOneWidget);
    });

    testWidgets('single-company users are not asked', (tester) async {
      installCreate();
      await openForm(tester);

      expect(find.byKey(const ValueKey('bomCompany')), findsNothing);
    });
  });

  group('type', () {
    Finder tile(String type) => find.byKey(ValueKey('bomType-$type'));

    bool ticked(WidgetTester tester, String type) => tester
        .widget<MoboCheckbox>(
          find.descendant(of: tile(type), matching: find.byType(MoboCheckbox)),
        )
        .value;

    testWidgets('the label is on the left and the checkbox on the right', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);

      for (final type in ['normal', 'phantom']) {
        final label = tester.getCenter(
          find.descendant(of: tile(type), matching: find.byType(Text)),
        );
        final box = tester.getCenter(
          find.descendant(of: tile(type), matching: find.byType(MoboCheckbox)),
        );
        final row = tester.getRect(tile(type));

        expect(label.dx, lessThan(box.dx), reason: type);
        // The box sits at the end of the row.
        expect(box.dx, greaterThan(row.right - 40), reason: type);
        expect(label.dx, lessThan(row.left + row.width / 2), reason: type);
      }
      expect(find.text('Manufacture this product'), findsOneWidget);
      expect(find.text('Kit'), findsOneWidget);
    });

    // The rows sit on the card, with no grey field background behind them.
    testWidgets('the type rows have no background or divider', (tester) async {
      installCreate();
      await openForm(tester);

      final filled = find.ancestor(
        of: tile('normal'),
        matching: find.byWidgetPredicate((widget) {
          if (widget is! DecoratedBox) return false;
          final decoration = widget.decoration;
          return decoration is BoxDecoration &&
              decoration.color == MoboTheme.inputFill(false);
        }),
      );
      expect(filled, findsNothing);

      final tileBox = find.descendant(
        of: tile('normal'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color ==
                  MoboTheme.inputFill(false),
        ),
      );
      expect(tileBox, findsNothing);

      // Nor a line between the two rows.
      expect(
        find.descendant(
          of: find
              .ancestor(of: tile('normal'), matching: find.byType(Column))
              .first,
          matching: find.byType(Divider),
        ),
        findsNothing,
      );
    });

    testWidgets('Manufacture is ticked to start with', (tester) async {
      installCreate();
      await openForm(tester);

      expect(ticked(tester, 'normal'), isTrue);
      expect(ticked(tester, 'phantom'), isFalse);
    });

    testWidgets('ticking Kit moves the tick', (tester) async {
      installCreate();
      await openForm(tester);

      await tester.tap(tile('phantom'));
      await tester.pump();

      expect(ticked(tester, 'phantom'), isTrue);
      expect(ticked(tester, 'normal'), isFalse);

      await tester.tap(tile('normal'));
      await tester.pump();
      expect(ticked(tester, 'normal'), isTrue);
      expect(ticked(tester, 'phantom'), isFalse);
    });

    // A type is required, so the ticked one cannot be cleared.
    testWidgets('tapping the ticked type keeps it ticked', (tester) async {
      installCreate();
      await openForm(tester);

      await tester.tap(tile('normal'));
      await tester.pump();

      expect(ticked(tester, 'normal'), isTrue);
      expect(ticked(tester, 'phantom'), isFalse);
    });

    testWidgets('the ticked type is what is created', (tester) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(tile('phantom'));
      await tester.pump();
      await tester.tap(saveButton());
      await settle(tester);

      expect((odoo.argsOf('mrp.bom.create').single as Map)['type'], 'phantom');
    });

    // A subcontracting BoM needs a subcontractor, which this form does not
    // take: it keeps its type, shown ticked, but the form cannot choose that
    // type for another BoM — only move away from it.
    testWidgets('a type the form cannot make is ticked and fixed', (
      tester,
    ) async {
      installSchema(odoo, OdooVersion.v18);
      installPickers(odoo);
      installBom(odoo, OdooVersion.v18, type: 'subcontract');
      await openForm(tester, bomId: 7);

      expect(find.text('Subcontracting'), findsOneWidget);
      expect(ticked(tester, 'subcontract'), isTrue);
      expect(
        tester
            .widget<MoboCheckbox>(
              find.descendant(
                of: tile('subcontract'),
                matching: find.byType(MoboCheckbox),
              ),
            )
            .onChanged,
        isNull,
        reason: 'it cannot be ticked by the user',
      );

      // Moving to Kit is allowed; the row it leaves is not offered again.
      await tester.tap(tile('phantom'));
      await tester.pump();
      expect(ticked(tester, 'phantom'), isTrue);
      expect(tile('subcontract'), findsNothing);
    });
  });

  group('unit', () {
    Finder unitField() => find.byKey(const ValueKey('bomUnit'));

    testWidgets('sits beside the quantity from the start', (tester) async {
      installCreate();
      await openForm(tester);

      expect(find.text('Unit'), findsWidgets);
      expect(unitField(), findsOneWidget);
      // On the same row as the quantity, as in Odoo.
      final quantity = tester.getCenter(
        find.byKey(const ValueKey('bomQuantity')),
      );
      final unit = tester.getCenter(unitField());
      expect(unit.dy, closeTo(quantity.dy, 6));
      expect(unit.dx, greaterThan(quantity.dx));
    });

    testWidgets('waits for a product, then starts as the product\'s unit', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);

      // Nothing to choose from before a product is picked.
      await tester.tap(unitField());
      await settle(tester);
      expect(find.text('Dozens'), findsNothing);

      await pickProduct(tester, 'Table');
      expect(find.text('Units'), findsOneWidget);
    });

    // On 19 and 20 Odoo lists every unit, each with its size next to the
    // product's own unit — not just the units of its family.
    testWidgets('lists every unit with its size, as Odoo does', (tester) async {
      installCreate(version: OdooVersion.v20);
      Map<String, dynamic> unit(
        int id,
        String name,
        String path,
        double factor, {
        double relativeFactor = 1,
        List<dynamic>? relativeTo,
      }) => {
        'id': id,
        'name': name,
        'parent_path': path,
        'factor': factor,
        'relative_factor': relativeFactor,
        'relative_uom_id': relativeTo ?? false,
      };
      odoo.on(
        'uom.uom.read',
        (_) => [
          {'id': 1, 'name': 'Units', 'parent_path': '1/', 'factor': 1},
        ],
      );
      odoo.on(
        'uom.uom.search_read',
        (_) => [
          unit(
            4,
            'Pack of 6',
            '1/4/',
            6,
            relativeFactor: 6,
            relativeTo: [1, 'Units'],
          ),
          unit(1, 'Units', '1/', 1),
          unit(10, 'Minutes', '9/10/', 1 / 60),
          unit(21, 'kg', '20/21/', 1000),
          unit(30, 'gal (US)', '30/', 3785.41),
        ],
      );
      odoo.on('decimal.precision.precision_get', (_) => 2);
      await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(unitField());
      await settle(tester);

      // The panel is a scrolling list: reach each unit by scrolling it.
      final panel = find.byType(ListView).last;
      Future<void> reveal(String text) => tester.scrollUntilVisible(
        find.text(text),
        60,
        scrollable: find.descendant(
          of: panel,
          matching: find.byType(Scrollable),
        ),
      );

      // The muted text under each name, as in Odoo's own list.
      for (final (name, size) in [
        ('Pack of 6', '6 Units'),
        ('Minutes', '0.02 Units'),
        ('kg', '1000 Units'),
        ('gal (US)', '3785.41 Units'),
      ]) {
        await reveal(name);
        expect(find.text(name), findsOneWidget, reason: name);
        expect(find.text(size), findsOneWidget, reason: name);
      }

      // A unit of another family can be chosen, and is what is created.
      await reveal('kg');
      await tester.tap(find.text('kg'));
      await settle(tester);
      await tester.tap(saveButton());
      await settle(tester);
      expect((odoo.argsOf('mrp.bom.create').single as Map)['uom_id'], 21);
    });

    testWidgets('can be changed to another unit of the product\'s family', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(unitField());
      await settle(tester);
      expect(find.text('Dozens'), findsOneWidget);
      await tester.tap(find.text('Dozens'));
      await settle(tester);

      expect(find.text('Dozens'), findsOneWidget);
      await tester.tap(saveButton());
      await settle(tester);

      final values = odoo.argsOf('mrp.bom.create').single as Map;
      expect(values['product_uom_id'], 2);
    });

    testWidgets('is written under the Odoo 20 name too', (tester) async {
      installCreate(version: OdooVersion.v20);
      await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(unitField());
      await settle(tester);
      await tester.tap(find.text('Dozens'));
      await settle(tester);
      await tester.tap(saveButton());
      await settle(tester);

      final values = odoo.argsOf('mrp.bom.create').single as Map;
      expect(values['uom_id'], 2);
      expect(values.containsKey('product_uom_id'), isFalse);
    });

    testWidgets('picking another product resets it to that product\'s unit', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');
      await tester.tap(unitField());
      await settle(tester);
      await tester.tap(find.text('Dozens'));
      await settle(tester);

      await tester.tap(find.text('Table'));
      await settle(tester);
      await tester.tap(find.text('Chair').last);
      await settle(tester);

      expect(find.text('Dozens'), findsNothing);
      expect(find.text('Units'), findsOneWidget);
    });

    testWidgets('an edited BoM keeps its unit and can change it', (
      tester,
    ) async {
      installSchema(odoo, OdooVersion.v18);
      installPickers(odoo);
      installBom(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.write', (_) => true);
      await openForm(tester, bomId: 7);

      expect(find.text('Units'), findsWidgets);
      await tester.tap(unitField());
      await settle(tester);
      await tester.tap(find.text('Dozens'));
      await settle(tester);
      await tester.tap(saveButton());
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.write'), [
        [7],
        {'product_uom_id': 2},
      ]);
    });

    testWidgets('a component row has its own unit, beside the quantity', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(find.text('Add Component'));
      await settle(tester);
      // Disabled until a product is chosen.
      expect(find.byKey(const ValueKey('rowUnit')), findsOneWidget);

      await tester.tap(find.text('Select product'));
      await settle(tester);
      await tester.tap(find.text('Wood').last);
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('rowUnit')));
      await settle(tester);
      // The options open in the overlay, outside the dialog's own subtree.
      await tester.tap(find.text('Dozens').last);
      await settle(tester);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await settle(tester);

      // The table shows it in its Unit column.
      expect(find.text('Dozens'), findsOneWidget);
      await tester.tap(saveButton());
      await settle(tester);

      final values = odoo.argsOf('mrp.bom.create').single as Map;
      final line = ((values['bom_line_ids'] as List).single as List)[2] as Map;
      expect(line['product_uom_id'], 2);
    });
  });

  group('operations', () {
    testWidgets('adds one with a work center and a duration', (tester) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');

      await openTab(tester, 'Operations');
      expect(find.text('No operations yet'), findsOneWidget);
      await tester.tap(find.text('Add Operation'));
      await settle(tester);
      expect(inDialog('Add Operation'), findsOneWidget);

      await tester.enterText(dialogFields().first, 'Assembly');
      await tester.tap(find.text('Select work center'));
      await settle(tester);
      await tester.tap(find.text('Bench').last);
      await settle(tester);
      // The duration is `HH:MM`, picked in the manufacturing order's sheet.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('operationDuration')))
            .controller
            ?.text,
        '01:00',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await settle(tester);

      // Drawn like a work order of a manufacturing order.
      expect(find.text('Operation: Assembly'), findsOneWidget);
      expect(find.text('Work Center: Bench'), findsOneWidget);
      expect(find.text('Expected Duration: 01:00'), findsOneWidget);

      await tester.tap(saveButton());
      await settle(tester);

      final values = odoo.argsOf('mrp.bom.create').single as Map;
      final operation =
          ((values['operation_ids'] as List).single as List)[2] as Map;
      expect(operation['name'], 'Assembly');
      expect(operation['workcenter_id'], 4);
      expect(operation['time_cycle_manual'], 60.0);
    });

    testWidgets('tapping the duration opens the duration sheet', (
      tester,
    ) async {
      installCreate();
      await openForm(tester);
      await pickProduct(tester, 'Table');
      await openTab(tester, 'Operations');
      await tester.tap(find.text('Add Operation'));
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('operationDuration')));
      await settle(tester);

      expect(find.text('Select Duration'), findsOneWidget);
    });

    testWidgets('an operation is edited and deleted from its card', (
      tester,
    ) async {
      installSchema(odoo, OdooVersion.v18);
      installPickers(odoo);
      installBom(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.write', (_) => true);
      await openForm(tester, bomId: 7);

      await openTab(tester, 'Operations');
      await tester.tap(find.text('Operation: Assemble'));
      await settle(tester);
      expect(find.text('Edit Operation'), findsOneWidget);
      // Delete and Save, not Cancel and Add.
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);

      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Operation: Assemble'), findsNothing);
      expect(find.text('No operations yet'), findsOneWidget);

      await tester.tap(saveButton());
      await settle(tester);
      expect(odoo.argsOf('mrp.bom.write'), [
        [7],
        {
          'operation_ids': [
            [2, 9, 0],
          ],
        },
      ]);
    });
  });

  group('when saving goes wrong', () {
    testWidgets('shows Odoo\'s reason and keeps what was typed', (
      tester,
    ) async {
      installCreate();
      odoo.on(
        'mrp.bom.create',
        (_) => throw OdooException({
          'code': 200,
          'message': 'Odoo Server Error',
          'data': {
            'name': 'odoo.exceptions.ValidationError',
            'message':
                'The current configuration is incorrect because it would '
                'create a cycle between these products: Table.',
          },
        }),
      );
      final result = await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(saveButton());
      await settle(tester);

      expect(find.textContaining('would create a cycle'), findsOneWidget);
      // Still on the form, still filled in, and savable again.
      expect(find.text('New Bill of Materials'), findsOneWidget);
      expect(find.text('Table'), findsOneWidget);
      expect(saveEnabled(tester), isTrue);
      expect(result.value, 'not popped');
    });

    testWidgets('offline says so and loses nothing', (tester) async {
      installCreate();
      var online = true;
      final result = await openForm(
        tester,
        custom: service(
          manager,
          ensureOnline: () async {
            if (!online) throw NoInternetException('x');
          },
        ),
      );
      await pickProduct(tester, 'Table');

      online = false;
      odoo.calls.clear();
      await tester.tap(saveButton());
      await settle(tester);

      expect(
        find.text(
          'No internet connection. Please check your network and try again.',
        ),
        findsOneWidget,
      );
      expect(odoo.callsTo('mrp.bom.create'), isEmpty);
      expect(find.text('Table'), findsOneWidget);
      expect(result.value, 'not popped');

      // Back online, the same form saves.
      online = true;
      await tester.tap(saveButton());
      await settle(tester);
      expect((result.value as BomSaveResult).id, 42);
    });

    testWidgets('blocks everything while saving', (tester) async {
      installCreate();
      final pending = Pending<dynamic>();
      odoo.on('mrp.bom.create', (_) => pending.future);
      await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(saveButton());
      await tester.pump(const Duration(milliseconds: 100));

      // The wait shows in the button, not in a dialog over the form.
      expect(find.text('Creating...'), findsOneWidget);
      // A second tap cannot start a second create.
      await tester.tap(saveButton(), warnIfMissed: false);
      await tester.pump();
      expect(odoo.callsTo('mrp.bom.create'), hasLength(1));

      pending.complete(42);
      await settle(tester);
    });
  });

  group('leaving', () {
    testWidgets('an untouched form closes without asking', (tester) async {
      installCreate();
      final result = await openForm(tester);

      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await settle(tester);

      expect(find.text('Discard Changes?'), findsNothing);
      expect(result.value, isNull);
    });

    testWidgets('a changed form asks before it is thrown away', (tester) async {
      installCreate();
      final result = await openForm(tester);
      await pickProduct(tester, 'Table');

      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await settle(tester);
      expect(find.text('Discard Changes?'), findsOneWidget);

      await tester.tap(find.text('Keep Editing'));
      await settle(tester);
      expect(find.text('New Bill of Materials'), findsOneWidget);
      expect(result.value, 'not popped');

      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await settle(tester);
      await tester.tap(find.text('Discard'));
      await settle(tester);
      expect(result.value, isNull);
      expect(odoo.callsTo('mrp.bom.create'), isEmpty);
    });
  });

  group('failing to load', () {
    testWidgets('says why, and Retry loads it again', (tester) async {
      installCreate();
      var failing = true;
      odoo.on('mrp.bom.fields_get', (_) {
        if (failing) throw TimeoutException('slow');
        return fieldsGetFor(OdooVersion.v18)['mrp.bom'];
      });

      await openForm(tester);
      expect(find.text('Something went wrong'), findsOneWidget);
      expect(
        find.text('The server took too long to answer. Please try again.'),
        findsOneWidget,
      );
      // There is nothing to save yet.
      expect(saveButton(), findsNothing);

      failing = false;
      await tester.tap(find.text('Retry'));
      await settle(tester);

      expect(find.text('New Bill of Materials'), findsOneWidget);
    });
  });

  group('edit', () {
    void installEdit({OdooVersion version = OdooVersion.v18}) {
      installSchema(odoo, version);
      installPickers(odoo);
      installBom(odoo, version);
      odoo.on('mrp.bom.write', (_) => true);
    }

    testWidgets('loads the record and cannot be saved until it changes', (
      tester,
    ) async {
      installEdit();
      await openForm(tester, bomId: 7);

      expect(find.text('Edit Bill of Materials'), findsOneWidget);
      expect(find.text('Table'), findsOneWidget);
      expect(find.text('Wood'), findsOneWidget);
      await openTab(tester, 'Operations');
      expect(find.text('Operation: Assemble'), findsOneWidget);
      await openTab(tester, 'By-products');
      expect(find.text('Sawdust'), findsOneWidget);
      expect(find.text('Save Changes'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
    });

    testWidgets('writes only what changed', (tester) async {
      installEdit();
      final result = await openForm(tester, bomId: 7);

      await tester.enterText(find.byKey(const ValueKey('bomQuantity')), '5');
      await tester.pump();
      expect(saveEnabled(tester), isTrue);

      await tester.tap(saveButton());
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.write'), [
        [7],
        {'product_qty': 5.0},
      ]);
      final saved = result.value as BomSaveResult;
      expect(saved.id, 7);
      expect(saved.created, isFalse);
    });

    testWidgets('typing a quantity of zero shows Odoo\'s rule', (tester) async {
      installEdit();
      await openForm(tester, bomId: 7);

      await tester.enterText(find.byKey(const ValueKey('bomQuantity')), '0');
      await tester.pump();

      expect(
        find.text('The quantity to produce must be positive!'),
        findsOneWidget,
      );
      expect(saveEnabled(tester), isFalse);
    });

    testWidgets('removing a component deletes that row', (tester) async {
      installEdit();
      await openForm(tester, bomId: 7);

      // Rows are removed from their own edit dialog, as in the manufacturing
      // order: tap the row, then Delete.
      await tester.tap(find.text('Wood'));
      await settle(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Wood'), findsNothing);
      expect(find.text('No components yet'), findsOneWidget);

      await tester.tap(saveButton());
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.write'), [
        [7],
        {
          'bom_line_ids': [
            [2, 1, 0],
          ],
        },
      ]);
    });

    testWidgets('editing a component updates that row', (tester) async {
      installEdit();
      await openForm(tester, bomId: 7);

      await tester.tap(find.text('Wood'));
      await settle(tester);
      expect(find.text('Edit Component'), findsOneWidget);

      await tester.enterText(dialogFields().first, '8');
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await settle(tester);

      await tester.tap(saveButton());
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.write'), [
        [7],
        {
          'bom_line_ids': [
            [
              1,
              1,
              {'product_qty': 8.0},
            ],
          ],
        },
      ]);
    });

    testWidgets('Odoo 20 writes the unit under its new name', (tester) async {
      installEdit(version: OdooVersion.v20);
      await openForm(tester, bomId: 7);

      // A new row brings the unit, under the name this server uses.
      await tester.tap(find.text('Add').first);
      await settle(tester);
      await tester.tap(find.text('Select product'));
      await settle(tester);
      await tester.tap(find.text('Wood').last);
      await settle(tester);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await settle(tester);

      await tester.tap(saveButton());
      await settle(tester);

      final commands =
          ((odoo.argsOf('mrp.bom.write')[1] as Map)['bom_line_ids'] as List);
      final created = (commands.single as List)[2] as Map;
      expect(created['uom_id'], 1);
      expect(created.containsKey('product_uom_id'), isFalse);
    });

    testWidgets('a record that is gone says so', (tester) async {
      installEdit();
      odoo.on('mrp.bom.search_read', (_) => <dynamic>[]);

      await openForm(tester, bomId: 7);

      expect(find.textContaining('could not be found'), findsOneWidget);
    });
  });
}
