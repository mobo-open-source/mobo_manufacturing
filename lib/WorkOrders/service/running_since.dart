import 'package:shared_preferences/shared_preferences.dart';

import '../model/work_order.dart';

/// When the signed-in user's running time line began, for each of the work
/// orders [workOrderIds] they are running.
///
/// `mrp.workorder.is_user_working` says *that* the user is working on a work
/// order, not since when, and a timer resumed from nothing but the booked
/// duration would start at the wrong value (a running line is booked only when
/// it is closed). The line is an open `mrp.workcenter.productivity` of the
/// user's, restricted to the productive kinds exactly like Odoo's
/// `_compute_working_users` — a block of the work center is an open line too,
/// but is not work. Identical on 17/18/19/20.
///
/// Best effort: an unreadable answer yields an empty map (the work orders are
/// then resumed from their booked duration alone) instead of an error, so a
/// failed lookup never fails the list it decorates. Work orders with no running
/// line are simply absent from the result.
Future<Map<int, DateTime>> fetchRunningSince(
  Future<dynamic> Function(Map<String, dynamic> payload) call,
  List<int> workOrderIds,
) async {
  if (workOrderIds.isEmpty) return const {};
  try {
    final prefs = await SharedPreferences.getInstance();
    final uid = prefs.getInt('userId') ?? 0;
    final lines = await call({
      'model': 'mrp.workcenter.productivity',
      'method': 'search_read',
      'args': [
        [
          ['workorder_id', 'in', workOrderIds],
          ['date_end', '=', false],
          [
            'loss_type',
            'in',
            const ['productive', 'performance'],
          ],
          if (uid > 0) ['user_id', '=', uid],
        ],
      ],
      'kwargs': {
        'fields': ['workorder_id', 'date_start'],
        'order': 'date_start asc',
      },
    });
    if (lines is! List) return const {};

    // A user can only have one open line per work order (an Odoo constraint);
    // should there ever be two, the earliest one wins.
    final since = <int, DateTime>{};
    for (final line in lines) {
      if (line is! Map) continue;
      final workOrder = line['workorder_id'];
      final id = workOrder is List && workOrder.isNotEmpty
          ? workOrder.first
          : null;
      final start = WorkOrder.parseOdooDateTime(line['date_start']);
      if (id is int && start != null) since.putIfAbsent(id, () => start);
    }
    return since;
  } catch (_) {
    return const {};
  }
}
