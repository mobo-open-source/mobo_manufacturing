import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Scrap/service/scrap_move_service.dart';
import 'package:mobo_manufacturing_app/Scrap/service/scrap_service.dart';

/// Draft and Done are in one section of the sheet, so they are alternatives. A
/// scrap is never both, so asking for both used to list nothing at all.
void main() {
  test('one status is that state', () {
    expect(ScrapService.listDomain(filter: ['done']), [
      ['state', '=', 'done'],
    ]);
    expect(ScrapMoveService.listDomain(filter: ['draft']), [
      ['is_scrap', '=', true],
      ['state', '=', 'draft'],
    ]);
  });

  test('both statuses list both kinds', () {
    expect(ScrapService.listDomain(filter: ['done', 'draft']), [
      [
        'state',
        'in',
        ['draft', 'done'],
      ],
    ]);
    expect(ScrapMoveService.listDomain(filter: ['done', 'draft']), [
      ['is_scrap', '=', true],
      [
        'state',
        'in',
        ['draft', 'done'],
      ],
    ]);
  });

  test('no status leaves it out', () {
    expect(ScrapService.listDomain(filter: const []), isEmpty);
    expect(ScrapMoveService.listDomain(), [
      ['is_scrap', '=', true],
    ]);
  });
}
