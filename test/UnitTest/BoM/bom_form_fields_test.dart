import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/model/bom_models.dart';
import 'package:mobo_manufacturing_app/BoM/pages/bom_form_page.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_payload.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';

import 'bom_fixtures.dart';
import 'bom_harness.dart';

/// The fields of Odoo's own bill of materials and operation forms beyond the
/// first ones: operation dependencies, batch size, continuous production,
/// notes, a component's operation / manual consumption / variants, and an
/// operation's duration mode, cost mode, dependencies, variants and worksheet.
///
/// Each one exists on some of the Odoo versions only (checked against the
/// 17, 18, 19 and 20 sources), so each is sent only where the server has it.
BomDraft _draft({
  String type = 'normal',
  List<BomComponent>? components,
  List<BomByproduct>? byproducts,
  List<BomOperation>? operations,
  int? variantId,
}) => BomDraft(
  productTemplateId: 10,
  productName: 'Table',
  variantId: variantId,
  quantity: 2,
  uomId: 1,
  uomName: 'Units',
  type: type,
  companyId: 1,
  components: components,
  byproducts: byproducts,
  operations: operations,
);

const _wood = BomComponent(
  productId: 21,
  productName: 'Wood',
  productTemplateId: 20,
  quantity: 4,
  uomId: 1,
  uomName: 'Units',
);

/// [_wood] as a saved row, which a record read from the server is.
const _savedWood = BomComponent(
  id: 1,
  productId: 21,
  productName: 'Wood',
  productTemplateId: 20,
  quantity: 4,
  uomId: 1,
  uomName: 'Units',
);

const _sawdust = BomByproduct(
  productId: 30,
  productName: 'Sawdust',
  quantity: 1,
  uomId: 1,
  costShare: 10,
);

const _assemble = BomOperation(
  id: 9,
  name: 'Assemble',
  workcenterId: 4,
  workcenterName: 'Bench',
  durationMinutes: 90,
);

Map<String, dynamic> _create(BomDraft draft, OdooVersion version) =>
    BomPayload.create(draft, schemaFor(version));

BomDetail _original({
  List<BomComponent> components = const [],
  List<BomByproduct> byproducts = const [],
  List<BomOperation> operations = const [],
  bool dependencies = false,
  String note = '',
}) => BomDetail(
  id: 7,
  productTemplateId: 10,
  productName: 'Table',
  quantity: 2,
  uomId: 1,
  uomName: 'Units',
  companyId: 1,
  consumption: 'warning',
  allowOperationDependencies: dependencies,
  note: note,
  components: components,
  byproducts: byproducts,
  operations: operations,
);

Map<String, dynamic> _update(
  BomDetail original,
  BomDraft edited,
  OdooVersion version,
) => BomPayload.update(original, edited, schemaFor(version));

void main() {
  group('BomSchema knows which version has which field', () {
    test('batch size is 19 and 20, continuous and notes are 20', () {
      expect(schemaFor(OdooVersion.v17).hasBatchSize, isFalse);
      expect(schemaFor(OdooVersion.v18).hasBatchSize, isFalse);
      expect(schemaFor(OdooVersion.v19).hasBatchSize, isTrue);
      expect(schemaFor(OdooVersion.v20).hasBatchSize, isTrue);

      expect(schemaFor(OdooVersion.v19).hasContinuous, isFalse);
      expect(schemaFor(OdooVersion.v20).hasContinuous, isTrue);
      expect(schemaFor(OdooVersion.v19).hasNote, isFalse);
      expect(schemaFor(OdooVersion.v20).hasNote, isTrue);
    });

    test('manual consumption and worksheets are 17 and 18, cost mode 19+', () {
      for (final version in [OdooVersion.v17, OdooVersion.v18]) {
        final schema = schemaFor(version);
        expect(schema.hasManualConsumption, isTrue, reason: '$version');
        expect(schema.hasWorksheet, isTrue, reason: '$version');
        expect(schema.hasCostMode, isFalse, reason: '$version');
        expect(schema.worksheetTypeOptions.keys, [
          'pdf',
          'google_slide',
          'text',
        ]);
        expect(schema.costModeOptions, isEmpty);
      }
      for (final version in [OdooVersion.v19, OdooVersion.v20]) {
        final schema = schemaFor(version);
        expect(schema.hasManualConsumption, isFalse, reason: '$version');
        expect(schema.hasWorksheet, isFalse, reason: '$version');
        expect(schema.hasCostMode, isTrue, reason: '$version');
        expect(schema.costModeOptions.keys, ['actual', 'estimated']);
        expect(schema.worksheetTypeOptions, isEmpty);
      }
    });

    test('field lists never name a field the server lacks', () {
      final v19 = schemaFor(OdooVersion.v19);
      expect(v19.detailFields, contains('batch_size'));
      expect(v19.detailFields, isNot(contains('continuous')));
      expect(v19.detailFields, isNot(contains('note')));
      expect(v19.lineReadFields, isNot(contains('manual_consumption')));
      expect(v19.operationReadFields, contains('cost_mode'));
      expect(v19.operationReadFields, isNot(contains('worksheet_type')));

      final v17 = schemaFor(OdooVersion.v17);
      expect(v17.detailFields, isNot(contains('batch_size')));
      expect(v17.lineReadFields, contains('manual_consumption'));
      expect(v17.operationReadFields, contains('worksheet_type'));
      expect(v17.operationReadFields, isNot(contains('cost_mode')));
    });
  });

  group('the new fields are read', () {
    test('a BoM with its settings', () {
      final detail = BomDetail.fromJson({
        'id': 7,
        'product_tmpl_id': [10, 'Table'],
        'allow_operation_dependencies': true,
        'enable_batch_size': true,
        'batch_size': 5.0,
        'continuous': true,
        'note': '<p>Mind the <b>glue</b> &amp; clamps</p><p>Dry overnight</p>',
      });

      expect(detail.allowOperationDependencies, isTrue);
      expect(detail.enableBatchSize, isTrue);
      expect(detail.batchSize, 5);
      expect(detail.continuous, isTrue);
      expect(detail.note, 'Mind the glue & clamps\nDry overnight');
    });

    test('a server without them reads as off', () {
      final detail = BomDetail.fromJson({
        'id': 7,
        'product_tmpl_id': [10, 'Table'],
      });

      expect(detail.allowOperationDependencies, isFalse);
      expect(detail.enableBatchSize, isFalse);
      expect(detail.continuous, isFalse);
      expect(detail.note, '');
    });

    test('a component and a by-product with their operation and variants', () {
      final line = BomComponent.fromJson({
        'id': 1,
        'product_id': [21, 'Wood'],
        'product_qty': 4.0,
        'operation_id': [9, 'Assemble'],
        'manual_consumption': true,
        'bom_product_template_attribute_value_ids': [100, 101],
      });
      expect(line.operationId, 9);
      expect(line.operationName, 'Assemble');
      expect(line.manualConsumption, isTrue);
      expect(line.attributeValueIds, [100, 101]);

      final byproduct = BomByproduct.fromJson({
        'id': 5,
        'product_id': [30, 'Sawdust'],
        'operation_id': false,
        'bom_product_template_attribute_value_ids': [],
      });
      expect(byproduct.operationId, isNull);
      expect(byproduct.attributeValueIds, isEmpty);
    });

    test('an operation with its duration mode, cost mode and worksheet', () {
      final operation = BomOperation.fromJson({
        'id': 9,
        'name': 'Assemble',
        'workcenter_id': [4, 'Bench'],
        'time_cycle_manual': 90.0,
        'time_mode': 'auto',
        'time_mode_batch': 20,
        'cost_mode': 'estimated',
        'blocked_by_operation_ids': [8],
        'bom_product_template_attribute_value_ids': [100],
        'worksheet_type': 'google_slide',
        'worksheet_google_slide': 'https://slides/1',
        'note': false,
      });

      expect(operation.timeMode, 'auto');
      expect(operation.timeModeBatch, 20);
      expect(operation.costMode, 'estimated');
      expect(operation.blockedByIds, [8]);
      expect(operation.attributeValueIds, [100]);
      expect(operation.worksheetType, 'google_slide');
      expect(operation.worksheetSlide, 'https://slides/1');
      expect(operation.worksheetNote, '');
    });

    test('an operation of an older server keeps its defaults', () {
      final operation = BomOperation.fromJson({
        'id': 9,
        'name': 'Assemble',
        'workcenter_id': [4, 'Bench'],
      });

      expect(operation.timeMode, 'manual');
      expect(operation.timeModeBatch, 10);
      expect(operation.costMode, isNull);
      expect(operation.worksheetType, isNull);
    });
  });

  group('creating sends the new fields where the version has them', () {
    test('dependencies on, on every version', () {
      for (final version in OdooVersion.values) {
        final values = _create(
          _draft()..allowOperationDependencies = true,
          version,
        );
        expect(values['allow_operation_dependencies'], isTrue);
      }
    });

    test('nothing is sent while a setting is at its default', () {
      final values = _create(_draft(), OdooVersion.v20);
      expect(values.containsKey('allow_operation_dependencies'), isFalse);
      expect(values.containsKey('enable_batch_size'), isFalse);
      expect(values.containsKey('continuous'), isFalse);
      expect(values.containsKey('note'), isFalse);
    });

    test('batch size is sent on 19 and 20, never on 17 or 18', () {
      final draft = _draft()
        ..enableBatchSize = true
        ..batchSize = 5;
      for (final version in [OdooVersion.v19, OdooVersion.v20]) {
        final values = _create(draft, version);
        expect(values['enable_batch_size'], isTrue, reason: '$version');
        expect(values['batch_size'], 5.0, reason: '$version');
      }
      for (final version in [OdooVersion.v17, OdooVersion.v18]) {
        final values = _create(draft, version);
        expect(values.containsKey('enable_batch_size'), isFalse);
        expect(values.containsKey('batch_size'), isFalse);
      }
    });

    test('a kit has no batch size or continuous production', () {
      final draft = _draft(type: 'phantom')
        ..enableBatchSize = true
        ..continuous = true;
      final values = _create(draft, OdooVersion.v20);
      expect(values.containsKey('enable_batch_size'), isFalse);
      expect(values.containsKey('continuous'), isFalse);
    });

    test('continuous production and notes are Odoo 20\'s', () {
      final draft = _draft()
        ..continuous = true
        ..note = 'Mind the glue\nDry <overnight>';

      final v20 = _create(draft, OdooVersion.v20);
      expect(v20['continuous'], isTrue);
      expect(v20['note'], '<p>Mind the glue</p><p>Dry &lt;overnight&gt;</p>');

      final v19 = _create(draft, OdooVersion.v19);
      expect(v19.containsKey('continuous'), isFalse);
      expect(v19.containsKey('note'), isFalse);
    });

    test('a component\'s operation, manual consumption and variants', () {
      final draft = _draft(
        components: [
          _wood.copyWith(
            operation: (id: 9, name: 'Assemble'),
            manualConsumption: true,
            attributeValueIds: [100, 101],
          ),
        ],
      );

      final v18 = _create(draft, OdooVersion.v18);
      final line = ((v18['bom_line_ids'] as List).single as List)[2] as Map;
      expect(line['operation_id'], 9);
      expect(line['manual_consumption'], isTrue);
      expect(line['bom_product_template_attribute_value_ids'], [
        [
          6,
          0,
          [100, 101],
        ],
      ]);

      // Odoo 19 dropped manual consumption from the line.
      final v19 = _create(draft, OdooVersion.v19);
      final newer = ((v19['bom_line_ids'] as List).single as List)[2] as Map;
      expect(newer.containsKey('manual_consumption'), isFalse);
      expect(newer['operation_id'], 9);
    });

    test('a bill of materials for one variant sends no variant limits', () {
      // Odoo refuses "Apply on Variants" together with a BoM for one variant.
      final draft = _draft(
        variantId: 55,
        components: [
          _wood.copyWith(attributeValueIds: [100]),
        ],
        byproducts: [
          _sawdust.copyWith(attributeValueIds: [100]),
        ],
        operations: [
          const BomOperation(
            name: 'Cut',
            workcenterId: 4,
            workcenterName: 'Bench',
            attributeValueIds: [100],
          ),
        ],
      );
      final values = _create(draft, OdooVersion.v20);

      Map row(String key) => ((values[key] as List).single as List)[2] as Map;
      expect(
        row(
          'bom_line_ids',
        ).containsKey('bom_product_template_attribute_value_ids'),
        isFalse,
      );
      expect(
        row(
          'byproduct_ids',
        ).containsKey('bom_product_template_attribute_value_ids'),
        isFalse,
      );
      expect(
        row(
          'operation_ids',
        ).containsKey('bom_product_template_attribute_value_ids'),
        isFalse,
      );
    });

    test('a by-product\'s operation and variants', () {
      final draft = _draft(
        byproducts: [
          _sawdust.copyWith(
            operation: (id: 9, name: 'Assemble'),
            attributeValueIds: [101],
          ),
        ],
      );
      final values = _create(draft, OdooVersion.v18);
      final row = ((values['byproduct_ids'] as List).single as List)[2] as Map;
      expect(row['operation_id'], 9);
      expect(row['bom_product_template_attribute_value_ids'], [
        [
          6,
          0,
          [101],
        ],
      ]);
    });

    test('an operation computed from the last work orders', () {
      final draft = _draft(
        operations: [
          const BomOperation(
            name: 'Cut',
            workcenterId: 4,
            workcenterName: 'Bench',
            timeMode: 'auto',
            timeModeBatch: 25,
            costMode: 'estimated',
          ),
        ],
      );
      final v19 = _create(draft, OdooVersion.v19);
      final operation =
          ((v19['operation_ids'] as List).single as List)[2] as Map;
      expect(operation['time_mode'], 'auto');
      expect(operation['time_mode_batch'], 25);
      expect(operation['cost_mode'], 'estimated');

      // Before 19 there is no cost mode to send.
      final v17 = _create(draft, OdooVersion.v17);
      final older = ((v17['operation_ids'] as List).single as List)[2] as Map;
      expect(older.containsKey('cost_mode'), isFalse);
    });

    test('a manual duration does not send the batch it would be based on', () {
      final values = _create(
        _draft(
          operations: [
            const BomOperation(
              name: 'Cut',
              workcenterId: 4,
              workcenterName: 'Bench',
            ),
          ],
        ),
        OdooVersion.v18,
      );
      final operation =
          ((values['operation_ids'] as List).single as List)[2] as Map;
      expect(operation['time_mode'], 'manual');
      expect(operation.containsKey('time_mode_batch'), isFalse);
    });

    test('an operation that waits for another one', () {
      final draft = _draft(
        operations: [
          _assemble,
          const BomOperation(
            name: 'Paint',
            workcenterId: 4,
            workcenterName: 'Bench',
            blockedByIds: [9],
          ),
        ],
      )..allowOperationDependencies = true;
      final values = _create(draft, OdooVersion.v18);
      final paint = ((values['operation_ids'] as List).last as List)[2] as Map;
      expect(paint['blocked_by_operation_ids'], [
        [
          6,
          0,
          [9],
        ],
      ]);
    });

    test('a worksheet is an Odoo 17-18 thing, and only its own content', () {
      const text = BomOperation(
        name: 'Cut',
        workcenterId: 4,
        workcenterName: 'Bench',
        worksheetType: 'text',
        worksheetNote: 'Wear gloves',
        worksheetSlide: 'https://ignored',
      );
      final v17 = _create(_draft(operations: [text]), OdooVersion.v17);
      final operation =
          ((v17['operation_ids'] as List).single as List)[2] as Map;
      expect(operation['worksheet_type'], 'text');
      expect(operation['note'], '<p>Wear gloves</p>');
      expect(operation.containsKey('worksheet_google_slide'), isFalse);

      final v20 = _create(_draft(operations: [text]), OdooVersion.v20);
      final newer = ((v20['operation_ids'] as List).single as List)[2] as Map;
      expect(newer.containsKey('worksheet_type'), isFalse);
      expect(newer.containsKey('note'), isFalse);

      const slide = BomOperation(
        name: 'Cut',
        workcenterId: 4,
        workcenterName: 'Bench',
        worksheetType: 'google_slide',
        worksheetSlide: ' https://slides/1 ',
      );
      final withSlide = _create(_draft(operations: [slide]), OdooVersion.v18);
      final sheet =
          ((withSlide['operation_ids'] as List).single as List)[2] as Map;
      expect(sheet['worksheet_google_slide'], 'https://slides/1');

      final pdf = text.copyWith(
        worksheetType: 'pdf',
        pdf: (data: 'JVBERi0=', name: 'sheet.pdf'),
      );
      final withPdf = _create(_draft(operations: [pdf]), OdooVersion.v18);
      final file =
          ((withPdf['operation_ids'] as List).single as List)[2] as Map;
      expect(file['worksheet'], 'JVBERi0=');
    });
  });

  group('editing writes only what changed', () {
    test('turning dependencies on', () {
      final values = _update(
        _original(),
        _draft()..allowOperationDependencies = true,
        OdooVersion.v18,
      );
      expect(values, {'allow_operation_dependencies': true});
    });

    test('an unchanged bill of materials writes nothing', () {
      final detail = _original(
        components: [
          _savedWood.copyWith(attributeValueIds: [100, 101]),
        ],
        operations: [_assemble],
        dependencies: true,
        note: 'Mind the glue',
      );
      final draft = BomDraft.fromDetail(detail);
      for (final version in OdooVersion.values) {
        expect(BomPayload.update(detail, draft, schemaFor(version)), isEmpty);
      }
    });

    test('batch size and continuous production, and clearing the notes', () {
      final detail = _original(note: 'Mind the glue');
      final draft = BomDraft.fromDetail(detail)
        ..enableBatchSize = true
        ..batchSize = 4
        ..continuous = true
        ..note = '';

      final values = _update(detail, draft, OdooVersion.v20);
      expect(values['enable_batch_size'], isTrue);
      expect(values['batch_size'], 4.0);
      expect(values['continuous'], isTrue);
      // Odoo's way of saying "nothing".
      expect(values['note'], false);
    });

    test('changing only the order of the variants writes nothing', () {
      final detail = _original(
        components: [
          _savedWood.copyWith(attributeValueIds: [100, 101]),
        ],
      );
      final draft = BomDraft.fromDetail(detail);
      draft.components[0] = draft.components[0].copyWith(
        attributeValueIds: [101, 100],
      );
      expect(_update(detail, draft, OdooVersion.v20), isEmpty);
    });

    test('moving a component to another operation', () {
      final saved = _savedWood.copyWith(operation: (id: 9, name: 'Assemble'));
      final detail = _original(components: [saved], operations: [_assemble]);
      final draft = BomDraft.fromDetail(detail);
      draft.components[0] = saved.copyWith(operation: (id: 12, name: 'Paint'));

      expect(_update(detail, draft, OdooVersion.v19)['bom_line_ids'], [
        [
          1,
          1,
          {'operation_id': 12},
        ],
      ]);
    });

    test('a component takes its operation off with false', () {
      const saved = BomComponent(
        id: 1,
        productId: 21,
        productName: 'Wood',
        quantity: 4,
        uomId: 1,
        operationId: 9,
        operationName: 'Assemble',
      );
      final detail = _original(components: [saved], operations: [_assemble]);
      final draft = BomDraft.fromDetail(detail);
      draft.components[0] = saved.copyWith(operation: (id: null, name: ''));

      expect(_update(detail, draft, OdooVersion.v19)['bom_line_ids'], [
        [
          1,
          1,
          {'operation_id': false},
        ],
      ]);
    });

    test('a saved operation changes its duration mode', () {
      final detail = _original(operations: [_assemble]);
      final draft = BomDraft.fromDetail(detail);
      draft.operations[0] = _assemble.copyWith(
        timeMode: 'auto',
        timeModeBatch: 30,
      );

      expect(_update(detail, draft, OdooVersion.v18)['operation_ids'], [
        [
          1,
          9,
          {'time_mode': 'auto', 'time_mode_batch': 30},
        ],
      ]);
    });

    test('leaving a saved PDF alone unless another one is chosen', () {
      const sheet = BomOperation(
        id: 9,
        name: 'Assemble',
        workcenterId: 4,
        workcenterName: 'Bench',
        worksheetType: 'pdf',
      );
      final detail = _original(operations: [sheet]);

      final untouched = BomDraft.fromDetail(detail);
      expect(_update(detail, untouched, OdooVersion.v18), isEmpty);

      final replaced = BomDraft.fromDetail(detail);
      replaced.operations[0] = sheet.copyWith(
        pdf: (data: 'JVBERi0=', name: 'new.pdf'),
      );
      expect(_update(detail, replaced, OdooVersion.v18)['operation_ids'], [
        [
          1,
          9,
          {'worksheet': 'JVBERi0='},
        ],
      ]);
    });

    test('a BoM that becomes one variant clears the variants of its rows', () {
      final detail = _original(
        components: [
          _savedWood.copyWith(attributeValueIds: [100]),
        ],
      );
      final draft = BomDraft.fromDetail(detail)..variantId = 55;

      final values = _update(detail, draft, OdooVersion.v20);
      expect(values['bom_line_ids'], [
        [
          1,
          1,
          {
            'bom_product_template_attribute_value_ids': [
              [6, 0, <int>[]],
            ],
          },
        ],
      ]);
    });
  });

  group('removing an operation lets go of what pointed at it', () {
    test('operations that waited for it, and rows that belonged to it', () {
      const paint = BomOperation(
        id: 12,
        name: 'Paint',
        workcenterId: 4,
        workcenterName: 'Bench',
        blockedByIds: [9, 14],
      );
      final draft = _draft(
        components: [_wood.copyWith(operation: (id: 9, name: 'Assemble'))],
        byproducts: [_sawdust.copyWith(operation: (id: 9, name: 'Assemble'))],
        operations: [_assemble, paint],
      );

      draft.removeOperationAt(0);

      expect(draft.operations.single.blockedByIds, [14]);
      expect(draft.components.single.operationId, isNull);
      expect(draft.components.single.operationName, '');
      expect(draft.byproducts.single.operationId, isNull);
    });

    test('an operation not saved yet has nothing pointing at it', () {
      final draft = _draft(
        components: [_wood.copyWith(operation: (id: 9, name: 'Assemble'))],
        operations: [
          const BomOperation(name: 'New', workcenterId: 4, workcenterName: ''),
        ],
      );
      draft.removeOperationAt(0);
      expect(draft.components.single.operationId, 9);
    });

    test('the payload never names an operation that is going away', () {
      final detail = _original(
        operations: [
          _assemble,
          const BomOperation(
            id: 12,
            name: 'Paint',
            workcenterId: 4,
            workcenterName: 'Bench',
            blockedByIds: [9],
          ),
        ],
      );
      final draft = BomDraft.fromDetail(detail);
      // Straight out of the list, as a stale draft would be.
      draft.operations.removeAt(0);

      final commands =
          _update(detail, draft, OdooVersion.v20)['operation_ids'] as List;
      expect(commands, hasLength(2));
      expect(commands.first, [
        1,
        12,
        {
          'blocked_by_operation_ids': [
            [6, 0, <int>[]],
          ],
        },
      ]);
      expect(commands.last, [2, 9, 0]);
    });
  });

  group('the batch size rule', () {
    test('must be positive once it is switched on', () {
      final draft = _draft()
        ..enableBatchSize = true
        ..batchSize = 0;
      expect(
        BomPayload.validate(draft)[BomFormField.batchSize],
        'The batch size must be positive!',
      );

      draft.batchSize = 2;
      expect(BomPayload.validate(draft), isEmpty);
    });

    test('is not checked while it is off, or for a kit', () {
      expect(
        BomPayload.validate(_draft()..batchSize = 0),
        isNot(contains(BomFormField.batchSize)),
      );
      expect(
        BomPayload.validate(
          _draft(type: 'phantom')
            ..enableBatchSize = true
            ..batchSize = 0,
        ),
        isNot(contains(BomFormField.batchSize)),
      );
    });
  });

  group('the form shows the fields each version has', () {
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

    Future<void> openForm(
      WidgetTester tester,
      OdooVersion version, {
      Set<String> groups = manager,
      int? bomId,
    }) async {
      installSchema(odoo, version);
      installPickers(odoo);
      installBom(odoo, version);
      odoo.on('mrp.bom.create', (_) => 42);
      odoo.on('mrp.bom.write', (_) => true);

      usePhoneScreen(tester, height: 6000);
      await tester.pumpWidget(
        bomApp(
          home: BomFormPage(
            bomId: bomId,
            service: serviceFor(
              odoo,
              server: 'fields-$serverNumber',
              groups: groups,
            ),
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets('Odoo 17: dependencies, no batch size, continuous or notes', (
      tester,
    ) async {
      await openForm(tester, OdooVersion.v17);

      expect(find.text('Custom Operation Dependencies'), findsOneWidget);
      expect(find.text('Batch Size'), findsNothing);
      expect(find.text('Continuous Production'), findsNothing);
      expect(find.text('Additional Notes'), findsNothing);
    });

    testWidgets('Odoo 19: batch size appears once it is switched on', (
      tester,
    ) async {
      await openForm(tester, OdooVersion.v19);

      expect(find.text('Batch Size'), findsOneWidget);
      expect(find.text('Batch Size Value'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('bomEnableBatchSize')));
      await tester.pump();
      expect(find.text('Batch Size Value'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('bomBatchSize')), '0');
      await tester.pump();
      expect(find.text('The batch size must be positive!'), findsOneWidget);
    });

    testWidgets('Odoo 20: continuous production and notes', (tester) async {
      await openForm(tester, OdooVersion.v20);

      expect(find.text('Continuous Production'), findsOneWidget);
      expect(find.text('Additional Notes'), findsOneWidget);
    });

    testWidgets('without the work orders group there is nothing to depend on', (
      tester,
    ) async {
      await openForm(
        tester,
        OdooVersion.v20,
        groups: const {'mrp.group_mrp_manager'},
      );

      expect(find.text('Custom Operation Dependencies'), findsNothing);
      expect(find.text('Continuous Production'), findsNothing);
    });

    testWidgets('creating with the settings on sends them', (tester) async {
      await openForm(tester, OdooVersion.v20);

      await tester.tap(find.text('Select the product to make'));
      await settle(tester);
      await tester.tap(find.text('Table').last);
      await settle(tester);

      await tester.tap(find.byKey(const ValueKey('bomOperationDependencies')));
      await tester.tap(find.byKey(const ValueKey('bomContinuous')));
      await tester.enterText(
        find.byKey(const ValueKey('bomNote')),
        'Dry overnight',
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('saveBom')));
      await settle(tester);

      final values = odoo.argsOf('mrp.bom.create').single as Map;
      expect(values['allow_operation_dependencies'], isTrue);
      expect(values['continuous'], isTrue);
      expect(values['note'], '<p>Dry overnight</p>');
    });

    testWidgets('editing: a component can be tied to a saved operation', (
      tester,
    ) async {
      await openForm(tester, OdooVersion.v19, bomId: 7);

      await tester.tap(find.text('Wood'));
      await settle(tester);
      expect(find.text('Consumed in Operation'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rowOperation')));
      await settle(tester);
      await tester.tap(find.text('Assemble').last);
      await settle(tester);

      await tester.tap(find.text('Save'));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('saveBom')));
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.write'), [
        [7],
        {
          'bom_line_ids': [
            [
              1,
              1,
              {'operation_id': 9},
            ],
          ],
        },
      ]);
    });

    testWidgets('editing: manual consumption is offered on 18, not on 19', (
      tester,
    ) async {
      await openForm(tester, OdooVersion.v18, bomId: 7);
      await tester.tap(find.text('Wood'));
      await settle(tester);
      expect(find.text('Manual Consumption'), findsOneWidget);
    });

    testWidgets('editing: no manual consumption on 19', (tester) async {
      await openForm(tester, OdooVersion.v19, bomId: 7);
      await tester.tap(find.text('Wood'));
      await settle(tester);
      expect(find.text('Manual Consumption'), findsNothing);
    });

    testWidgets('editing: the operation dialog has Odoo\'s fields', (
      tester,
    ) async {
      await openForm(tester, OdooVersion.v19, bomId: 7);
      await tester.ensureVisible(find.text('Operations'));
      await tester.tap(find.text('Operations'));
      await settle(tester);
      await tester.tap(find.text('Operation: Assemble'));
      await settle(tester);

      expect(find.text('Duration Computation'), findsOneWidget);
      expect(find.text('Cost based on'), findsOneWidget);
      // No worksheet on 19, no batch while the duration is set by hand.
      expect(find.text('Worksheet'), findsNothing);
      expect(find.text('Based on the Last Work Orders'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('operationTimeMode')));
      await settle(tester);
      await tester.tap(find.text('Compute based on tracked time').last);
      await settle(tester);
      expect(find.text('Based on the Last Work Orders'), findsOneWidget);
    });

    testWidgets('editing: the operation dialog has a worksheet on 17', (
      tester,
    ) async {
      await openForm(tester, OdooVersion.v17, bomId: 7);
      await tester.ensureVisible(find.text('Operations'));
      await tester.tap(find.text('Operations'));
      await settle(tester);
      await tester.tap(find.text('Operation: Assemble'));
      await settle(tester);

      expect(find.text('Worksheet'), findsOneWidget);
      expect(find.text('Cost based on'), findsNothing);
    });
  });
}
