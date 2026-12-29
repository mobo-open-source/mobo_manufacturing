import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/bom.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/services/mo_display.dart';

void main() {
  group('the unit of an order', () {
    test('is product_uom_id on 17 to 19', () {
      expect(
        moUnitName({
          'product_uom_id': [1, 'Units'],
        }),
        'Units',
      );
    });

    test('is uom_id on 20', () {
      expect(
        moUnitName({
          'uom_id': [4, 'kg'],
        }),
        'kg',
      );
    });

    test('is nothing when the record has neither', () {
      expect(moUnitName({'product_uom_id': false}), '');
    });
  });

  group('a quantity', () {
    test('reads as Odoo shows it, with the unit', () {
      expect(
        moQuantityText(3.0, {
          'product_uom_id': [1, 'Units'],
        }),
        '3.00 Units',
      );
      expect(
        moQuantityText(0.5, {
          'uom_id': [4, 'kg'],
        }),
        '0.50 kg',
      );
    });

    test('without a unit is just the number', () {
      expect(moQuantityText(2, {}), '2.00');
      expect(moQuantityText(null, {}), '0.00');
    });
  });

  group('the start of an order, as Odoo\'s list says it', () {
    final now = DateTime(2026, 12, 2, 15);
    String? label(String raw) => moStartLabel(raw, now: now)?.text;
    // Odoo sends UTC; noon UTC is the same calendar day in nearly every zone.
    String utc(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')} 12:00:00';

    test('yesterday, today, tomorrow', () {
      expect(label(utc(DateTime(2026, 12, 1))), 'Yesterday');
      expect(label(utc(DateTime(2026, 12, 2))), 'Today');
      expect(label(utc(DateTime(2026, 12, 3))), 'Tomorrow');
    });

    test('days ago and days ahead', () {
      expect(label(utc(DateTime(2026, 11, 5))), '27 days ago');
      expect(label(utc(DateTime(2026, 12, 6))), 'In 4 days');
    });

    test('beyond 99 days, the date itself', () {
      expect(label(utc(DateTime(2026, 1, 10))), '10/01/2026');
    });

    test('past is red, today orange', () {
      expect(
        moStartLabel(utc(DateTime(2026, 11, 30)), now: now)!.isPast,
        isTrue,
      );
      expect(
        moStartLabel(utc(DateTime(2026, 12, 2)), now: now)!.isToday,
        isTrue,
      );
    });

    test('no date, no label', () {
      expect(moStartLabel(null), isNull);
      expect(moStartLabel(false), isNull);
      expect(moStartLabel(''), isNull);
    });
  });

  group('New MO choices', () {
    test('a product reads as Odoo labels it: reference and variant', () {
      final product = Product.fromJson({
        'id': 7,
        'name': 'Stool',
        'display_name': '[D_0045_G] Stool (Green)',
      });
      expect(product.name, '[D_0045_G] Stool (Green)');
      expect(Product.fromJson({'id': 1, 'name': 'Stool'}).name, 'Stool');
    });

    test('a BoM reads as Odoo labels it, else by its product', () {
      expect(
        Bom.fromJson({
          'id': 3,
          'display_name': 'B-1: [D_0045] Stool',
          'product_tmpl_id': [9, 'Stool'],
        }).name,
        'B-1: [D_0045] Stool',
      );
      expect(
        Bom.fromJson({
          'id': 3,
          'product_tmpl_id': [9, 'Stool'],
        }).name,
        'Stool',
      );
    });

    test('the BoMs of a variant are Odoo\'s bom_id domain', () {
      expect(MoFormService.bomDomainForProduct(42, companyId: 1), [
        ['type', '=', 'normal'],
        '|',
        ['product_id', '=', 42],
        '&',
        ['product_id', '=', false],
        ['product_tmpl_id.product_variant_ids', '=', 42],
        [
          'company_id',
          'in',
          [false, 1],
        ],
      ]);
    });
  });
}
