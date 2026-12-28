import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/utils/stable_order.dart';

class _Row {
  final int id;
  final String label;

  const _Row(this.id, this.label);

  @override
  String toString() => '$id:$label';
}

int _id(_Row row) => row.id;

void main() {
  group('replaceInPlace', () {
    test('swaps in the fresh version without moving anything', () {
      final current = [_Row(1, 'a'), _Row(2, 'b'), _Row(3, 'c')];
      // The server hands the started row back first - that must not matter.
      final fresh = [_Row(3, 'c-started'), _Row(1, 'a'), _Row(2, 'b')];

      final result = replaceInPlace(current, fresh, _id);

      expect(result.map((r) => r.id), [1, 2, 3]);
      expect(result.map((r) => r.label), ['a', 'b', 'c-started']);
    });

    test('keeps a row the server did not return', () {
      final current = [_Row(1, 'a'), _Row(2, 'b')];

      final result = replaceInPlace(current, [_Row(2, 'b2')], _id);

      expect(result.map((r) => r.label), ['a', 'b2']);
    });

    test('never adds rows that were not on screen', () {
      final current = [_Row(1, 'a')];

      final result = replaceInPlace(current, [
        _Row(1, 'a'),
        _Row(9, 'new'),
      ], _id);

      expect(result.map((r) => r.id), [1]);
    });

    test('an empty list stays empty', () {
      expect(replaceInPlace<_Row>([], [_Row(1, 'a')], _id), isEmpty);
    });
  });

  group('keepOrder', () {
    test('puts the fresh rows back in the order the user was looking at', () {
      final previous = [_Row(1, 'a'), _Row(2, 'b'), _Row(3, 'c')];
      final fresh = [_Row(3, 'c'), _Row(1, 'a'), _Row(2, 'b')];

      expect(keepOrder(previous, fresh, _id).map((r) => r.id), [1, 2, 3]);
    });

    test('uses the fresh data of each row', () {
      final previous = [_Row(1, 'a'), _Row(2, 'b')];
      final fresh = [_Row(2, 'b-done'), _Row(1, 'a')];

      expect(keepOrder(previous, fresh, _id).map((r) => r.label), [
        'a',
        'b-done',
      ]);
    });

    test('new rows follow the known ones, in the order the server gave', () {
      final previous = [_Row(1, 'a'), _Row(2, 'b')];
      final fresh = [_Row(8, 'x'), _Row(2, 'b'), _Row(9, 'y'), _Row(1, 'a')];

      expect(keepOrder(previous, fresh, _id).map((r) => r.id), [1, 2, 8, 9]);
    });

    test('rows that no longer exist are dropped', () {
      final previous = [_Row(1, 'a'), _Row(2, 'b'), _Row(3, 'c')];

      expect(
        keepOrder(previous, [_Row(3, 'c'), _Row(1, 'a')], _id).map((r) => r.id),
        [1, 3],
      );
    });

    test('the first load keeps the server order', () {
      final fresh = [_Row(3, 'c'), _Row(1, 'a')];

      expect(keepOrder<_Row>([], fresh, _id), same(fresh));
    });
  });
}
