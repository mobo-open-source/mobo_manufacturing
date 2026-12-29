import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_lot_info.dart';

/// The Lot/Serial Number field follows the `lot_producing_id` block of the Odoo
/// MO form view, which differs between 17/18 and 19. Each case cites the view
/// attribute it mirrors.
void main() {
  Map<String, dynamic> mo({
    String state = 'confirmed',
    dynamic tracking = 'serial',
    num qty = 1,
    dynamic lot = false, // 17/18: [id, name] | false
    List<int>? lots, // 19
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
    'product_id': [12, '[D_0045_N] Stool (Navy)'],
    'company_id': [1, 'My Company'],
  };

  MoLotInfo info(Map<String, dynamic> record, int major) =>
      MoLotInfo.fromMo(record, major: major);

  group('Odoo 17 / 18 (lot_producing_id)', () {
    test('reads the many2one pair', () {
      final i = info(mo(lot: [5, 'SN-0001']), 17);
      expect(i.lotField, 'lot_producing_id');
      expect(i.lotIds, [5]);
      expect(i.lotName, 'SN-0001');
      expect(i.productId, 12);
      expect(i.companyId, 1);
    });

    test('shows for every tracked state except draft', () {
      for (final state in [
        'confirmed',
        'progress',
        'to_close',
        'done',
        'cancel',
      ]) {
        expect(info(mo(state: state), 18).isVisible, isTrue, reason: state);
      }
      expect(info(mo(state: 'draft'), 18).isVisible, isFalse);
    });

    test('untracked products never show the field', () {
      expect(info(mo(tracking: 'none'), 17).isVisible, isFalse);
      // Odoo reports an unset selection as `false`.
      expect(info(mo(tracking: false), 17).isVisible, isFalse);
    });

    test('Generate is offered only while no lot is set', () {
      expect(info(mo(), 17).canGenerate, isTrue);
      expect(info(mo(lot: [5, 'SN-0001']), 17).canGenerate, isFalse);
    });

    test('a set lot can be changed or cleared', () {
      final i = info(mo(tracking: 'lot', lot: [5, 'LOT-1']), 18);
      expect(i.canPick, isTrue);
      expect(i.canClear, isTrue);
    });

    test('nothing can be changed once the order is done', () {
      final i = info(mo(state: 'done', lot: [5, 'SN-0001']), 17);
      expect(i.isVisible, isTrue);
      expect(i.canGenerate || i.canPick || i.canClear, isFalse);
    });

    test('Mass Produce follows the server flag', () {
      expect(info(mo(qty: 5, massProduce: true), 17).canMassProduce, isTrue);
      expect(info(mo(qty: 5), 17).canMassProduce, isFalse);
    });

    test('an unset many2one is no lot', () {
      expect(info(mo(lot: false), 17).hasLots, isFalse);
    });
  });

  group('Odoo 19 (lot_producing_ids)', () {
    test('reads the many2many ids', () {
      final i = info(mo(lots: [5, 6]), 19);
      expect(i.lotField, 'lot_producing_ids');
      expect(i.lotIds, [5, 6]);
      expect(i.usesManyLots, isTrue);
    });

    test('hidden for cancelled orders and for done serial batches', () {
      expect(info(mo(state: 'cancel'), 19).isVisible, isFalse);
      expect(info(mo(state: 'done', qty: 3), 19).isVisible, isFalse);
      expect(info(mo(state: 'done', qty: 1), 19).isVisible, isTrue);
      expect(
        info(mo(state: 'done', tracking: 'lot', qty: 3), 19).isVisible,
        isTrue,
      );
    });

    test('a single-unit serial order behaves like a plain lot field', () {
      final empty = info(mo(lots: const []), 19);
      expect(empty.canGenerate, isTrue);
      expect(empty.canPick, isTrue);
      expect(empty.generateLabel, 'Generate Serial');

      final set = info(mo(lots: [5]), 19);
      expect(set.canGenerate, isFalse, reason: 'qty == 1 and already set');
      expect(set.canPick, isFalse, reason: 'readonly="lot_producing_ids"');
      expect(set.canClear, isTrue);
    });

    test('a serial batch shows a count and can only add via Generate', () {
      final i = info(mo(qty: 5, lots: [1, 2, 3], serialCount: 3), 19);
      expect(i.showsSerialCount, isTrue);
      expect(i.canPick, isFalse);
      expect(i.canGenerate, isTrue, reason: 'secondary Generate when qty != 1');
      expect(i.canClear, isFalse);
    });

    test('lot tracking keeps the single-lot rules', () {
      final empty = info(mo(tracking: 'lot', qty: 8, lots: const []), 19);
      expect(empty.canGenerate, isTrue);
      expect(empty.generateLabel, 'Generate Lot');
      expect(empty.showsSerialCount, isFalse);

      final set = info(mo(tracking: 'lot', qty: 8, lots: [4]), 19);
      expect(set.canGenerate, isFalse);
      expect(set.canClear, isTrue);
    });
  });

  group('Odoo 20 (lot_producing_ids, reworded buttons)', () {
    test('reads the many2many like 19', () {
      final i = info(mo(lots: [5, 6]), 20);
      expect(i.lotField, 'lot_producing_ids');
      expect(i.usesManyLots, isTrue);
      expect(i.lotIds, [5, 6]);
    });

    test('words the buttons as the 20 form does', () {
      expect(
        info(mo(lots: const []), 20).generateLabel,
        'Generate Serial Numbers',
      );
      expect(
        info(mo(tracking: 'lot', qty: 8, lots: const []), 20).generateLabel,
        'Generate Lot Number',
      );
      expect(
        info(mo(qty: 5, lots: [1, 2], serialCount: 2), 20).generateLabel,
        'Edit Serial Numbers',
      );
    });

    test('Edit Serial Numbers needs more than one unit or number', () {
      // `(serial_numbers_count <= 1 and product_qty <= 1)` hides it.
      expect(
        info(mo(qty: 1, lots: [1], serialCount: 1), 20).canGenerate,
        isFalse,
      );
      expect(
        info(mo(qty: 3, lots: [1], serialCount: 1), 20).canGenerate,
        isTrue,
      );
      expect(
        info(mo(qty: 1, lots: [1, 2], serialCount: 2), 20).canGenerate,
        isTrue,
      );
    });

    test('Clear is refused once several serials are set, even for qty 1', () {
      // 19 only looked at the quantity; 20 also looks at the count.
      final severalSerialsSingleUnit = mo(qty: 1, lots: [1, 2], serialCount: 2);
      expect(info(severalSerialsSingleUnit, 19).canClear, isTrue);
      expect(info(severalSerialsSingleUnit, 20).canClear, isFalse);
    });

    test('a single serial or a lot can still be cleared', () {
      expect(info(mo(qty: 1, lots: [1], serialCount: 1), 20).canClear, isTrue);
      expect(info(mo(tracking: 'lot', qty: 8, lots: [4]), 20).canClear, isTrue);
    });

    test('hidden for cancelled orders and done serial batches, like 19', () {
      expect(info(mo(state: 'cancel'), 20).isVisible, isFalse);
      expect(info(mo(state: 'done', qty: 3), 20).isVisible, isFalse);
      expect(info(mo(state: 'done', qty: 1), 20).isVisible, isTrue);
    });

    test('19 keeps its own wording and rules', () {
      expect(info(mo(lots: const []), 19).generateLabel, 'Generate Serial');
      expect(
        info(mo(qty: 1, lots: [1], serialCount: 1), 19).canGenerate,
        isFalse,
      );
    });

    test('a lot is only required to finish up to 19', () {
      // 20's `button_mark_done` creates the missing lot(s) itself.
      for (final major in [17, 18, 19]) {
        expect(info(mo(), major).requiredToFinish, isTrue, reason: '$major');
      }
      expect(info(mo(), 20).requiredToFinish, isFalse);
    });
  });

  group('primaryLotId', () {
    test('reads either field', () {
      expect(
        MoLotInfo.primaryLotId({
          'lot_producing_id': [5, 'A'],
        }),
        5,
      );
      expect(
        MoLotInfo.primaryLotId({
          'lot_producing_ids': [9, 10],
        }),
        9,
      );
    });

    test('is null when no lot is set', () {
      expect(MoLotInfo.primaryLotId({'lot_producing_id': false}), isNull);
      expect(MoLotInfo.primaryLotId({'lot_producing_ids': <int>[]}), isNull);
      expect(MoLotInfo.primaryLotId({}), isNull);
    });
  });
}
