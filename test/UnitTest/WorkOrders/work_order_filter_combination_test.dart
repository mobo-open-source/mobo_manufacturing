import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/WorkOrders/service/work_order_filters.dart';

/// The status chips of the Work Orders sheet are alternatives; *Late* is a
/// section of its own and applies on top of them, as in Odoo's search view.
void main() {
  final now = DateTime(2026, 11, 24);
  const ready = ['state', '=', 'ready'];
  const progress = ['state', '=', 'progress'];
  final late = [
    '&',
    ['date_start', '<', '2026-11-24'],
    ready,
  ];

  List<dynamic> domain(List<String> statuses) =>
      workOrderStatusesDomain(statuses, usesBlockedState: false, now: now);

  test('no status is no domain', () {
    expect(domain([]), isEmpty);
  });

  test('statuses are alternatives', () {
    expect(domain(['ready', 'progress']), ['|', ready, progress]);
  });

  test('Late alone is the late work orders', () {
    expect(domain(['late']), late);
  });

  test('Late with a status narrows it, it does not add to it', () {
    expect(domain(['ready', 'late']), [ready, ...late]);
  });

  test('Late with several statuses applies to all of them', () {
    expect(domain(['late', 'ready', 'progress']), [
      '|',
      ready,
      progress,
      ...late,
    ]);
  });
}
