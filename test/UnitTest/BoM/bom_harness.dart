import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/bloc/bom_bloc.dart';
import 'package:mobo_manufacturing_app/core/navigation/global_keys.dart';
import 'package:mobo_manufacturing_app/core/providers/motion_provider.dart';
import 'package:provider/provider.dart';

import 'bom_fixtures.dart';

/// The app around a screen, as `main.dart` builds it: the providers sit above
/// the `MaterialApp`, so every pushed route sees them, and the snackbars go
/// through the global messenger key like the real ones.
Widget bomApp({required Widget home, BomBloc? bloc}) {
  Widget app = MaterialApp(
    scaffoldMessengerKey: scaffoldMessengerKey,
    // The default ink sparkle shader does not load under `flutter test`, and
    // fails every tap on a Material button.
    theme: ThemeData(splashFactory: NoSplash.splashFactory),
    home: home,
  );

  if (bloc != null) app = BlocProvider.value(value: bloc, child: app);

  return ChangeNotifierProvider<MotionProvider>(
    create: (_) => MotionProvider()..setReduceMotion(true),
    child: app,
  );
}

/// A phone-sized screen, so nothing is laid out for a desktop window.
void usePhoneScreen(WidgetTester tester, {double height = 2200}) {
  tester.view.physicalSize = Size(1080, height);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Lets pending futures and a few frames run, without waiting for animations
/// that never end (a shimmer, a Lottie).
Future<void> settle(WidgetTester tester, {int frames = 6}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// A `mrp.bom` header row as `search_read` returns it, in the unit field of
/// [version].
Map<String, dynamic> bomHeader({
  required OdooVersion version,
  int id = 7,
  dynamic code = 'T-1',
  String type = 'normal',
  bool active = true,
  double quantity = 2,
}) {
  final unit = version == OdooVersion.v20 ? 'uom_id' : 'product_uom_id';
  return {
    'id': id,
    'code': code,
    'active': active,
    'type': type,
    'product_tmpl_id': [10, 'Table'],
    'product_id': false,
    'product_qty': quantity,
    unit: [1, 'Units'],
    'company_id': [1, 'My Company'],
    'ready_to_produce': 'all_available',
    if (version != OdooVersion.v20) 'consumption': 'warning',
    'produce_delay': 3,
    'days_to_prepare_mo': 1,
    'picking_type_id': false,
    'sequence': 1,
    'bom_line_ids': [1],
    'byproduct_ids': [5],
    'operation_ids': [9],
  };
}

/// Teaches [odoo] a whole bill of materials (id 7) as [version] answers.
void installBom(
  FakeOdoo odoo,
  OdooVersion version, {
  bool active = true,
  String type = 'normal',
  List<Map<String, dynamic>>? lines,
}) {
  final unit = version == OdooVersion.v20 ? 'uom_id' : 'product_uom_id';

  odoo.on(
    'mrp.bom.search_read',
    (_) => [bomHeader(version: version, active: active, type: type)],
  );
  odoo.on('mrp.bom.search_count', (_) => 1);
  odoo.on(
    'mrp.bom.line.search_read',
    (_) =>
        lines ??
        [
          {
            'id': 1,
            'product_id': [21, 'Wood'],
            'product_tmpl_id': [20, 'Wood'],
            'product_qty': 4.0,
            unit: [1, 'Units'],
            'sequence': 1,
            'operation_id': false,
            'child_bom_id': false,
          },
        ],
  );
  odoo.on(
    'mrp.bom.byproduct.search_read',
    (_) => [
      {
        'id': 5,
        'product_id': [30, 'Sawdust'],
        'product_qty': 1.0,
        unit: [1, 'Units'],
        'cost_share': 10.0,
        'sequence': 1,
      },
    ],
  );
  odoo.on(
    'mrp.routing.workcenter.search_read',
    (_) => [
      {
        'id': 9,
        'name': 'Assemble',
        'workcenter_id': [4, 'Bench'],
        'time_cycle_manual': 90.0,
        'sequence': 100,
      },
    ],
  );
}

/// Teaches [odoo] the pickers of the form.
void installPickers(FakeOdoo odoo) {
  odoo.on(
    'product.template.name_search',
    (_) => [
      [10, 'Table'],
      [11, 'Chair'],
    ],
  );
  odoo.on(
    'product.template.read',
    (_) => [
      {
        'id': 10,
        'uom_id': [1, 'Units'],
      },
      {
        'id': 11,
        'uom_id': [1, 'Units'],
      },
    ],
  );
  odoo.on(
    'product.product.name_search',
    (_) => [
      [21, 'Wood'],
    ],
  );
  odoo.on(
    'product.product.read',
    (_) => [
      {
        'id': 21,
        'uom_id': [1, 'Units'],
        'product_tmpl_id': [20, 'Wood'],
      },
    ],
  );
  // The units of the product's category (17-18) or family (19-20).
  odoo.on(
    'uom.uom.read',
    (_) => [
      {'id': 1, 'parent_path': '1/'},
    ],
  );
  odoo.on(
    'uom.uom.search_read',
    (_) => [
      {'id': 1, 'name': 'Units'},
      {'id': 2, 'name': 'Dozens'},
    ],
  );
  // The variant values of the finished product (Apply on Variants).
  odoo.on(
    'product.template.attribute.value.search_read',
    (_) => [
      {'id': 100, 'display_name': 'Color: Red'},
      {'id': 101, 'display_name': 'Color: Blue'},
    ],
  );
  odoo.on(
    'mrp.workcenter.name_search',
    (_) => [
      [4, 'Bench'],
    ],
  );
  odoo.on(
    'res.company.name_search',
    (_) => [
      [1, 'My Company'],
    ],
  );
}

/// A call that stays pending until [complete] is called — to look at a screen
/// while it is loading.
class Pending<T> {
  final Completer<T> _completer = Completer<T>();

  Future<T> get future => _completer.future;

  void complete(T value) => _completer.complete(value);
}
