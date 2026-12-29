import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';

StockMove line(
  int id, {
  int product = 7,
  double toConsume = 2,
  double qty = 0,
}) => StockMove(
  id: id,
  productId: [product, 'Product $product'],
  toConsume: toConsume,
  quantity: qty,
  picked: false,
);

void main() {
  group('StockMove.lineSignature', () {
    test('the same lines give the same signature', () {
      expect(
        StockMove.lineSignature([line(1), line(2)]),
        StockMove.lineSignature([line(1), line(2)]),
      );
    });

    test('an added line changes it', () {
      expect(
        StockMove.lineSignature([line(1), line(2)]),
        isNot(StockMove.lineSignature([line(1)])),
      );
    });

    test('a removed line changes it', () {
      expect(
        StockMove.lineSignature([line(1)]),
        isNot(StockMove.lineSignature([line(1), line(2)])),
      );
    });

    test('a changed product or quantity changes it', () {
      final before = StockMove.lineSignature([line(1)]);
      expect(StockMove.lineSignature([line(1, product: 8)]), isNot(before));
      expect(StockMove.lineSignature([line(1, toConsume: 3)]), isNot(before));
      expect(StockMove.lineSignature([line(1, qty: 1)]), isNot(before));
    });

    test('a line with no product does not throw', () {
      expect(StockMove.lineSignature([StockMove(id: 1, picked: false)]), [
        '1:null:null:null',
      ]);
    });
  });
}
