import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/model/bom_models.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_payload.dart';

import 'bom_fixtures.dart';

BomDraft draft({
  String type = 'normal',
  List<BomComponent>? components,
  List<BomByproduct>? byproducts,
  List<BomOperation>? operations,
}) => BomDraft(
  productTemplateId: 10,
  productName: 'Table',
  quantity: 2,
  uomId: 1,
  uomName: 'Units',
  type: type,
  companyId: 1,
  consumption: 'warning',
  components: components,
  byproducts: byproducts,
  operations: operations,
);

const wood = BomComponent(
  productId: 21,
  productName: 'Wood',
  productTemplateId: 20,
  quantity: 4,
  uomId: 1,
  uomName: 'Units',
);

void main() {
  group('BomSchema across Odoo versions', () {
    // Odoo 20 renamed the unit of measure field on all three BoM models; a
    // `write` naming the old one is rejected as a whole.
    test('the unit field is `uom_id` only on Odoo 20', () {
      for (final version in [
        OdooVersion.v17,
        OdooVersion.v18,
        OdooVersion.v19,
      ]) {
        final schema = schemaFor(version);
        expect(schema.bomUom, 'product_uom_id', reason: '$version');
        expect(schema.lineUom, 'product_uom_id', reason: '$version');
        expect(schema.byproductUom, 'product_uom_id', reason: '$version');
      }
      final v20 = schemaFor(OdooVersion.v20);
      expect(v20.bomUom, 'uom_id');
      expect(v20.lineUom, 'uom_id');
      expect(v20.byproductUom, 'uom_id');
    });

    test('consumption exists on 17-19 and is gone on 20', () {
      expect(schemaFor(OdooVersion.v17).hasConsumption, isTrue);
      expect(schemaFor(OdooVersion.v18).hasConsumption, isTrue);
      expect(schemaFor(OdooVersion.v19).hasConsumption, isTrue);
      expect(schemaFor(OdooVersion.v20).hasConsumption, isFalse);
      expect(schemaFor(OdooVersion.v20).consumptionOptions, isEmpty);
    });

    test('unit categories exist on 17-18 only', () {
      expect(schemaFor(OdooVersion.v17).uomHasCategory, isTrue);
      expect(schemaFor(OdooVersion.v18).uomHasCategory, isTrue);
      expect(schemaFor(OdooVersion.v19).uomHasCategory, isFalse);
      expect(schemaFor(OdooVersion.v20).uomHasCategory, isFalse);
    });

    // `read` raises an access error for a field the model lacks, so a field
    // list must never name one.
    test('field lists only name fields the server has', () {
      final v20 = schemaFor(OdooVersion.v20);
      expect(v20.listFields, contains('uom_id'));
      expect(v20.listFields, isNot(contains('product_uom_id')));
      expect(v20.detailFields, isNot(contains('consumption')));

      final v17 = schemaFor(OdooVersion.v17);
      expect(v17.listFields, contains('product_uom_id'));
      expect(v17.listFields, isNot(contains('uom_id')));
      expect(v17.detailFields, contains('consumption'));
      expect(v17.lineReadFields, contains('product_uom_id'));
      expect(v17.byproductReadFields, contains('cost_share'));
    });

    test('the type options come from the server, with its labels', () {
      final schema = schemaFor(OdooVersion.v19);
      expect(schema.typeOptions, {
        'normal': 'Manufacture this product',
        'phantom': 'Kit',
      });
      expect(schema.typeLabel('phantom'), 'Kit');
      // A type the server added (mrp_subcontracting) still gets a label.
      expect(schema.typeLabel('subcontract'), 'Subcontracting');
    });
  });

  group('BomPayload.create', () {
    test('sends the unit under the name of the server version', () {
      final line = draft(components: [wood]);

      final v19 = BomPayload.create(line, schemaFor(OdooVersion.v19));
      expect(v19['product_uom_id'], 1);
      expect(v19.containsKey('uom_id'), isFalse);
      final line19 =
          ((v19['bom_line_ids'] as List).single as List)[2]
              as Map<String, dynamic>;
      expect(line19['product_uom_id'], 1);
      expect(line19.containsKey('uom_id'), isFalse);

      final v20 = BomPayload.create(line, schemaFor(OdooVersion.v20));
      expect(v20['uom_id'], 1);
      expect(v20.containsKey('product_uom_id'), isFalse);
      final line20 =
          ((v20['bom_line_ids'] as List).single as List)[2]
              as Map<String, dynamic>;
      expect(line20['uom_id'], 1);
      expect(line20.containsKey('product_uom_id'), isFalse);
    });

    test('sends consumption on 17-19 and leaves it out on 20', () {
      final bom = draft();
      expect(
        BomPayload.create(bom, schemaFor(OdooVersion.v18))['consumption'],
        'warning',
      );
      expect(
        BomPayload.create(
          bom,
          schemaFor(OdooVersion.v20),
        ).containsKey('consumption'),
        isFalse,
      );
    });

    test('has the header fields Odoo requires', () {
      final values = BomPayload.create(draft(), schemaFor(OdooVersion.v17));
      expect(values['product_tmpl_id'], 10);
      expect(values['product_qty'], 2);
      expect(values['type'], 'normal');
      expect(values['ready_to_produce'], 'all_available');
      expect(values.containsKey('code'), isFalse);
      expect(values.containsKey('product_id'), isFalse);
    });

    // Leaving `company_id` out means "the current company"; a bill of
    // materials visible to everybody has to say so with `false`.
    test('always sends the company, false when visible to all', () {
      final shared = draft()..companyId = null;
      expect(
        BomPayload.create(shared, schemaFor(OdooVersion.v17))['company_id'],
        false,
      );
      expect(
        BomPayload.create(draft(), schemaFor(OdooVersion.v17))['company_id'],
        1,
      );
    });

    test('numbers the new rows in the order they were added', () {
      final two = draft(
        components: [
          wood,
          wood.copyWith(productId: 22, productName: 'Nails'),
        ],
      );
      final lines =
          BomPayload.create(two, schemaFor(OdooVersion.v18))['bom_line_ids']
              as List;
      expect(lines.map((c) => (c as List)[0]), [0, 0]);
      expect(lines.map((c) => ((c as List)[2] as Map)['sequence']).toList(), [
        1,
        2,
      ]);
      expect(lines.map((c) => ((c as List)[2] as Map)['product_id']).toList(), [
        21,
        22,
      ]);
    });

    test('an operation is created with a manual duration', () {
      final bom = draft(
        operations: [
          const BomOperation(
            name: ' Cut ',
            workcenterId: 3,
            workcenterName: 'Saw',
            durationMinutes: 45,
          ),
        ],
      );
      final operation =
          ((BomPayload.create(bom, schemaFor(OdooVersion.v19))['operation_ids']
                      as List)
                  .single
              as List)[2];
      expect(operation, {
        'name': 'Cut',
        'workcenter_id': 3,
        'time_mode': 'manual',
        'time_cycle_manual': 45.0,
        'sequence': 10,
      });
    });

    // Odoo's view hides these for a kit, which is only exploded into its
    // components, and `invisible` fields are never sent.
    test('a kit leaves out by-products and production settings', () {
      final kit = draft(
        type: 'phantom',
        components: [wood],
        byproducts: [const BomByproduct(productId: 30, productName: 'Sawdust')],
      );
      final values = BomPayload.create(kit, schemaFor(OdooVersion.v17));
      expect(values.containsKey('byproduct_ids'), isFalse);
      expect(values.containsKey('ready_to_produce'), isFalse);
      expect(values.containsKey('consumption'), isFalse);
      expect(values.containsKey('produce_delay'), isFalse);
      expect(values['bom_line_ids'], hasLength(1));
    });

    test('a by-product carries its cost share', () {
      final bom = draft(
        byproducts: [
          const BomByproduct(
            productId: 30,
            productName: 'Sawdust',
            quantity: 3,
            uomId: 1,
            costShare: 15,
          ),
        ],
      );
      final byproduct =
          ((BomPayload.create(bom, schemaFor(OdooVersion.v20))['byproduct_ids']
                          as List)
                      .single
                  as List)[2]
              as Map;
      expect(byproduct['cost_share'], 15);
      expect(byproduct['uom_id'], 1);
      expect(byproduct['product_qty'], 3);
    });
  });

  group('BomPayload.update', () {
    BomDetail original({
      List<BomComponent> components = const [wood],
      List<BomOperation> operations = const [],
    }) => BomDetail(
      id: 7,
      code: 'T-1',
      productTemplateId: 10,
      productName: 'Table',
      quantity: 2,
      uomId: 1,
      uomName: 'Units',
      companyId: 1,
      consumption: 'warning',
      components: components,
      operations: operations,
    );

    test('sends nothing when nothing changed', () {
      const line = BomComponent(
        id: 100,
        productId: 21,
        productName: 'Wood',
        quantity: 4,
        uomId: 1,
      );
      final saved = original(components: [line]);
      expect(
        BomPayload.update(
          saved,
          BomDraft.fromDetail(saved),
          schemaFor(OdooVersion.v18),
        ),
        isEmpty,
      );
    });

    test('sends only the header fields that changed', () {
      final saved = original(components: const []);
      final edited = BomDraft.fromDetail(saved)
        ..quantity = 5
        ..code = ' T-2 ';
      expect(BomPayload.update(saved, edited, schemaFor(OdooVersion.v20)), {
        'product_qty': 5.0,
        'code': 'T-2',
      });
    });

    test('clearing the reference or the company writes false', () {
      final saved = original(components: const []);
      final edited = BomDraft.fromDetail(saved)
        ..code = ''
        ..companyId = null;
      expect(BomPayload.update(saved, edited, schemaFor(OdooVersion.v18)), {
        'code': false,
        'company_id': false,
      });
    });

    test('changing the unit writes the field of the server version', () {
      final saved = original(components: const []);
      final edited = BomDraft.fromDetail(saved)..uomId = 5;
      expect(BomPayload.update(saved, edited, schemaFor(OdooVersion.v19)), {
        'product_uom_id': 5,
      });
      expect(BomPayload.update(saved, edited, schemaFor(OdooVersion.v20)), {
        'uom_id': 5,
      });
    });

    test('creates, updates and deletes rows with one2many commands', () {
      const kept = BomComponent(
        id: 100,
        productId: 21,
        productName: 'Wood',
        quantity: 4,
        uomId: 1,
        sequence: 3,
      );
      const removed = BomComponent(
        id: 101,
        productId: 22,
        productName: 'Nails',
        quantity: 10,
        uomId: 1,
        sequence: 5,
      );
      final saved = original(components: [kept, removed]);

      final edited = BomDraft.fromDetail(saved);
      edited.components
        ..removeWhere((c) => c.id == 101)
        ..[0] = kept.copyWith(quantity: 6)
        ..add(
          const BomComponent(
            productId: 23,
            productName: 'Glue',
            quantity: 1,
            uomId: 2,
          ),
        );

      final commands =
          BomPayload.update(
                saved,
                edited,
                schemaFor(OdooVersion.v17),
              )['bom_line_ids']
              as List;

      expect(commands, [
        [
          1,
          100,
          {'product_qty': 6.0},
        ],
        [
          0,
          0,
          {
            'product_id': 23,
            'product_qty': 1.0,
            'product_uom_id': 2,
            // After every existing row (the highest is 5), so it lands last
            // even where the rows were reordered in Odoo's web client.
            'sequence': 6,
          },
        ],
        [2, 101, 0],
      ]);
    });

    test('swapping a component also writes the new product\'s unit', () {
      const line = BomComponent(
        id: 100,
        productId: 21,
        productName: 'Wood',
        quantity: 4,
        uomId: 1,
      );
      final saved = original(components: [line]);
      final edited = BomDraft.fromDetail(saved);
      edited.components[0] = line.copyWith(
        productId: 24,
        productName: 'Metal',
        uomId: 9,
      );

      expect(
        BomPayload.update(
          saved,
          edited,
          schemaFor(OdooVersion.v20),
        )['bom_line_ids'],
        [
          [
            1,
            100,
            {'product_id': 24, 'uom_id': 9},
          ],
        ],
      );
    });

    test('switching to a kit stops sending production settings', () {
      final saved = original(components: const []);
      final edited = BomDraft.fromDetail(saved)
        ..type = 'phantom'
        ..produceDelay = 4;
      expect(BomPayload.update(saved, edited, schemaFor(OdooVersion.v18)), {
        'type': 'phantom',
      });
    });
  });

  group('BomPayload.validate', () {
    test('a valid draft has no problems', () {
      expect(BomPayload.validate(draft(components: [wood])), isEmpty);
    });

    test('needs a product and a positive quantity', () {
      final empty = BomDraft(quantity: 0);
      final problems = BomPayload.validate(empty);
      expect(
        problems.keys,
        containsAll([BomFormField.product, BomFormField.quantity]),
      );
      expect(
        problems[BomFormField.quantity],
        'The quantity to produce must be positive!',
      );
    });

    test('a component may not be the product itself', () {
      final bom = draft(components: [wood.copyWith(productTemplateId: 10)]);
      expect(
        BomPayload.validate(bom)[BomFormField.components],
        contains('cannot be a component of its own bill of materials'),
      );
    });

    test('a by-product may not be the product itself', () {
      final bom = draft(
        byproducts: [
          const BomByproduct(
            productId: 30,
            productName: 'Table',
            productTemplateId: 10,
          ),
        ],
      );
      expect(
        BomPayload.validate(bom)[BomFormField.byproducts],
        contains('should not be the same as the BoM product'),
      );
    });

    test('cost shares may not add up to more than 100', () {
      final bom = draft(
        byproducts: [
          const BomByproduct(productId: 30, productName: 'A', costShare: 60),
          const BomByproduct(productId: 31, productName: 'B', costShare: 45),
        ],
      );
      expect(
        BomPayload.validate(bom)[BomFormField.byproducts],
        "The total cost share for a BoM's by-products cannot exceed 100.",
      );
    });

    test('a kit is not checked for by-products it will not send', () {
      final kit = draft(
        type: 'phantom',
        byproducts: [
          const BomByproduct(productId: 30, productName: 'A', costShare: 500),
        ],
      );
      expect(BomPayload.validate(kit), isEmpty);
    });

    test('an operation needs a name and a work center', () {
      final bom = draft(
        operations: [
          const BomOperation(name: '', workcenterId: 0, workcenterName: ''),
        ],
      );
      expect(
        BomPayload.validate(bom)[BomFormField.operations],
        'Every operation needs a name and a work center.',
      );
    });
  });

  group('BomDraft', () {
    test('sameAs tells a changed draft from an untouched copy', () {
      final original = draft(components: [wood]);
      final copy = original.clone();
      expect(copy.sameAs(original), isTrue);

      copy.components.add(wood.copyWith(productId: 99));
      expect(copy.sameAs(original), isFalse);
      // The clone owns its lists: the original was not touched.
      expect(original.components, hasLength(1));
    });

    test('a reference that only gained spaces is not a change', () {
      final original = draft()..code = 'T-1';
      final copy = original.clone()..code = ' T-1 ';
      expect(copy.sameAs(original), isTrue);
    });
  });
}
