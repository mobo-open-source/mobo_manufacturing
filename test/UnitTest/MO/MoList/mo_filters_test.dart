import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/services/mo_filters.dart';

/// The filters of the Manufacturing Orders sheet combine as Odoo's search view
/// combines them: the chips of a section are alternatives, and the sections all
/// apply. Choosing Draft and To Do used to list To Do alone, which holds Draft,
/// so the Draft chip seemed to do nothing.
void main() {
  const draft = ['state', '=', 'draft'];
  const confirmed = ['state', '=', 'confirmed'];
  const toDo = [
    'state',
    'in',
    ['draft', 'confirmed', 'progress', 'to_close'],
  ];

  List<dynamic> domain(List<String> filters, {bool hasIsDelayed = false}) =>
      manufacturingOrderFilterDomain(filters, hasIsDelayed: hasIsDelayed);

  test('no filter is no domain', () {
    expect(domain([]), isEmpty);
  });

  test('one filter is its own condition', () {
    expect(domain(['draft']), [draft]);
    expect(domain(['to_do']), [toDo]);
  });

  test('chips of two sections both apply: Draft and To Do', () {
    // No `|`: an order has to be a draft one *and* a to-do one.
    expect(domain(['draft', 'to_do']), [draft, toDo]);
  });

  test('chips of one section are alternatives: Draft and Confirmed', () {
    expect(domain(['draft', 'confirm']), ['|', draft, confirmed]);
  });

  test('alternatives within a section, then the other sections', () {
    expect(domain(['to_do', 'confirm', 'draft', 'mo_ready']), [
      '|',
      draft,
      confirmed,
      ['reservation_state', '=', 'assigned'],
      toDo,
    ]);
  });

  test('the order the chips were tapped in changes nothing', () {
    expect(domain(['to_do', 'draft']), domain(['draft', 'to_do']));
    expect(
      domain(['mo_ready', 'confirm', 'draft']),
      domain(['draft', 'mo_ready', 'confirm']),
    );
  });

  test('a filter of several terms stays whole next to the others', () {
    expect(domain(['delays', 'draft'], hasIsDelayed: true), [
      draft,
      '|',
      ['delay_alert_date', '!=', false],
      ['is_delayed', '=', true],
    ]);
  });

  test('a key the sheet does not have is left out', () {
    expect(domain(['nonsense']), isEmpty);
    expect(domain(['nonsense', 'draft']), [draft]);
  });

  test('every chip of the sheet selects something', () {
    for (final section in manufacturingOrderFilterSections.entries) {
      for (final chip in section.value.entries) {
        expect(
          domain([chip.value]),
          isNotEmpty,
          reason: '${section.key} › ${chip.key} (${chip.value}) has no domain',
        );
      }
    }
  });

  test('a key belongs to one section only', () {
    final keys = [
      for (final section in manufacturingOrderFilterSections.values)
        ...section.values,
    ];
    expect(keys.toSet(), hasLength(keys.length));
  });
}
