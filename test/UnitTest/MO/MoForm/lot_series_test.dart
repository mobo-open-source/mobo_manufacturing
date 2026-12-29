import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/services/lot_service.dart';

/// `LotService.generateLotNames` must produce exactly what Odoo's
/// `stock.lot.generate_lot_names` does (identical in 17, 18 and 19).
///
/// The expectations below were produced by running the real method extracted
/// from the Odoo 17/18/19 sources, not written by hand.
void main() {
  group('LotService.generateLotNames', () {
    const odooCases = <(String, int, List<String>)>[
      ('SN001', 5, ['SN001', 'SN002', 'SN003', 'SN004', 'SN005']),
      ('SN009', 3, ['SN009', 'SN010', 'SN011']),
      ('SN99', 3, ['SN99', 'SN100', 'SN101']),
      ('LOT', 3, ['LOT0', 'LOT1', 'LOT2']),
      ('0', 4, ['0', '1', '2', '3']),
      (
        'BAV023B00001S00001',
        4,
        [
          'BAV023B00001S00001',
          'BAV023B00001S00002',
          'BAV023B00001S00003',
          'BAV023B00001S00004',
        ],
      ),
      ('A11B1', 3, ['A11B1', 'A11B2', 'A11B3']),
      ('2024-001', 3, ['2024-001', '2024-002', '2024-003']),
      ('D_0045_N', 3, ['D_0045_N', 'D_0046_N', 'D_0047_N']),
      ('SN-0099', 3, ['SN-0099', 'SN-0100', 'SN-0101']),
      (
        '99999999999999999999',
        3,
        [
          '99999999999999999999',
          '100000000000000000000',
          '100000000000000000001',
        ],
      ),
      ('S/N 0001 B', 3, ['S/N 0001 B', 'S/N 0002 B', 'S/N 0003 B']),
      ('', 2, ['0', '1']),
      ('007', 3, ['007', '008', '009']),
      ('123', 0, <String>[]),
    ];

    for (final (first, count, expected) in odooCases) {
      test('"$first" x $count', () {
        expect(LotService.generateLotNames(first, count), expected);
      });
    }

    test('a negative count yields nothing', () {
      expect(LotService.generateLotNames('SN001', -3), isEmpty);
    });
  });

  group('LotService.parseSerialNumbers', () {
    test('drops blank lines and trims each serial', () {
      expect(LotService.parseSerialNumbers('  SN1 \n\nSN2\r\n   \nSN3'), [
        'SN1',
        'SN2',
        'SN3',
      ]);
    });

    test('empty text has no serials', () {
      expect(LotService.parseSerialNumbers(''), isEmpty);
    });
  });

  group('LotService.duplicateSerials', () {
    test('reports each repeated serial once', () {
      expect(
        LotService.duplicateSerials(['A', 'B', 'A', 'C', 'A', 'B']),
        unorderedEquals(['A', 'B']),
      );
    });

    test('is empty when every serial is unique', () {
      expect(LotService.duplicateSerials(['A', 'B', 'C']), isEmpty);
    });
  });
}
