import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/model/bom_models.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_fields.dart';

void main() {
  group('Odoo values', () {
    // Odoo answers an empty field with `false`, which must never reach the
    // screen as the word "false".
    test('an unset text or many2one is empty, not "false"', () {
      expect(odooText(false), '');
      expect(odooText(null), '');
      expect(odooText('T-1'), 'T-1');
      expect(many2oneId(false), isNull);
      expect(many2oneName(false), '');
      expect(many2oneId([4, 'Units']), 4);
      expect(many2oneName([4, 'Units']), 'Units');
      expect(odooNumber(false), 0);
      expect(odooInt(false), 0);
      expect(odooInt(3.0), 3);
    });

    // Odoo 20 renamed the unit of measure field; a response only has one.
    test('the unit is read from either field name', () {
      expect(
        uomValue({
          'product_uom_id': [1, 'Units'],
        }),
        [1, 'Units'],
      );
      expect(
        uomValue({
          'uom_id': [2, 'Dozens'],
        }),
        [2, 'Dozens'],
      );
      expect(uomValue({}), isNull);
    });
  });

  group('BomItem.fromJson', () {
    Map<String, dynamic> json({String unitField = 'product_uom_id'}) => {
      'id': 7,
      'code': false,
      'product_tmpl_id': [10, 'Table'],
      'product_id': [11, 'Table (Oak)'],
      'type': 'phantom',
      'product_qty': 2.5,
      unitField: [1, 'Units'],
      'company_id': false,
      'active': false,
      'bom_line_ids': [1, 2],
      'byproduct_ids': [3],
      'operation_ids': [],
    };

    test('reads a row on every Odoo version', () {
      for (final unitField in ['product_uom_id', 'uom_id']) {
        final item = BomItem.fromJson(json(unitField: unitField));
        expect(item.uomName, 'Units', reason: unitField);
        expect(item.title, 'Table');
        expect(item.code, '');
        expect(item.variantName, 'Table (Oak)');
        expect(item.type, 'phantom');
        expect(item.quantity, 2.5);
        expect(item.companyName, '');
        expect(item.active, isFalse);
        expect(item.componentCount, 2);
        expect(item.byproductCount, 1);
        expect(item.operationCount, 0);
      }
    });

    test('a row without a product still has a title', () {
      expect(BomItem.fromJson({'id': 1}).title, 'Bill of Materials');
    });
  });

  group('BomDetail', () {
    test('keeps the consumption only where the server has it', () {
      final json = {
        'id': 1,
        'product_tmpl_id': [10, 'Table'],
        'consumption': 'strict',
      };
      expect(BomDetail.fromJson(json).consumption, 'strict');
      expect(
        BomDetail.fromJson({
          'id': 1,
          'product_tmpl_id': [10, 'Table'],
        }).consumption,
        isNull,
      );
      // `false` is what Odoo answers for an unset selection.
      expect(
        BomDetail.fromJson({
          'id': 1,
          'product_tmpl_id': [10, 'Table'],
          'consumption': false,
        }).consumption,
        isNull,
      );
    });

    test('the title carries the reference like Odoo\'s display name', () {
      expect(
        BomDetail.fromJson({
          'id': 1,
          'code': 'T-1',
          'product_tmpl_id': [10, 'Table'],
        }).title,
        '[T-1] Table',
      );
      expect(
        BomDetail.fromJson({
          'id': 1,
          'code': false,
          'product_tmpl_id': [10, 'Table'],
        }).title,
        'Table',
      );
    });

    test('a kit is told apart from a manufactured BoM', () {
      BomDetail of(String type) => BomDetail.fromJson({
        'id': 1,
        'type': type,
        'product_tmpl_id': [10, 'Table'],
      });
      expect(of('phantom').isKit, isTrue);
      expect(of('normal').isKit, isFalse);
    });
  });

  group('rows', () {
    test('a component knows its sub-assembly and where it is consumed', () {
      final component = BomComponent.fromJson({
        'id': 1,
        'product_id': [21, 'Wood'],
        'product_tmpl_id': [20, 'Wood'],
        'product_qty': 4,
        'uom_id': [1, 'Units'],
        'sequence': 3,
        'operation_id': [9, 'Cut'],
        'child_bom_id': [5, 'Wood BoM'],
      });
      expect(component.uomName, 'Units');
      expect(component.productTemplateId, 20);
      expect(component.operationName, 'Cut');
      expect(component.hasSubBom, isTrue);
      expect(component.sequence, 3);
    });

    test('an operation reads its manual duration', () {
      final operation = BomOperation.fromJson({
        'id': 9,
        'name': 'Cut',
        'workcenter_id': [4, 'Saw'],
        'time_cycle_manual': 45,
        'sequence': 10,
      });
      expect(operation.durationMinutes, 45);
      expect(operation.workcenterName, 'Saw');
    });

    test('copyWith keeps the row\'s identity', () {
      const component = BomComponent(
        id: 5,
        productId: 21,
        productName: 'Wood',
        sequence: 7,
      );
      final changed = component.copyWith(quantity: 9);
      expect(changed.id, 5);
      expect(changed.sequence, 7);
      expect(changed.quantity, 9);
    });
  });

  group('formatting', () {
    test('quantities drop needless zeros', () {
      expect(formatQuantity(2), '2');
      expect(formatQuantity(2.5), '2.5');
      expect(formatQuantity(0.25), '0.25');
      expect(formatQuantity(1.2345), '1.2345');
      expect(formatQuantity(0), '0');
      expect(formatQuantity(100), '100');
    });

    test('durations read as hours and minutes', () {
      expect(formatMinutes(45), '45 min');
      expect(formatMinutes(60), '1 h');
      expect(formatMinutes(90), '1 h 30 min');
      expect(formatMinutes(0), '0 min');
    });

    test('BoM types have short labels', () {
      expect(bomTypeLabel('normal'), 'Manufacture');
      expect(bomTypeLabel('phantom'), 'Kit');
      expect(bomTypeLabel('subcontract'), 'Subcontracting');
      expect(bomTypeLabel('some_new_type'), 'Some new type');
    });
  });

  group('number input', () {
    test('accepts a comma as the decimal point', () {
      expect(parseDecimal('2,5'), 2.5);
      expect(parseDecimal(' 3.25 '), 3.25);
      expect(parseDecimal('4'), 4);
    });

    test('anything else is not a number', () {
      expect(parseDecimal(''), isNull);
      expect(parseDecimal('abc'), isNull);
      expect(parseDecimal('1.2.3'), isNull);
    });
  });
}
