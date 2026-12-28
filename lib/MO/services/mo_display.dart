import 'package:flutter/painting.dart';
import 'package:intl/intl.dart';

import '../../shared/widgets/mobo/mobo_theme.dart';

/// The colour of a manufacturing order's state, from the status palette mobo
/// CRM uses: Draft orange, Confirmed and Done green, In Progress blue, To Close
/// teal, Cancelled red.
Color moStateColor(String? state) {
  switch ((state ?? '').toLowerCase()) {
    case 'draft':
      return StatusColors.orange;
    case 'confirmed':
    case 'done':
      return StatusColors.green;
    case 'progress':
      return StatusColors.blue;
    case 'to_close':
      return StatusColors.teal;
    case 'cancel':
      return StatusColors.red;
    default:
      return StatusColors.grey;
  }
}

/// The unit a manufacturing order is made in: `product_uom_id` on Odoo 17 to
/// 19, `uom_id` on 20. Empty when the record carries neither.
String moUnitName(Map<dynamic, dynamic> mo) {
  for (final field in const ['product_uom_id', 'uom_id']) {
    final value = mo[field];
    if (value is List && value.length > 1 && value[1] is String) {
      return value[1] as String;
    }
  }
  return '';
}

/// [quantity] as Odoo's lists show it, with the order's unit: `3.00 Units`.
String moQuantityText(dynamic quantity, Map<dynamic, dynamic> mo) {
  final number = quantity is num ? quantity : num.tryParse('$quantity') ?? 0;
  final unit = moUnitName(mo);
  final text = number.toStringAsFixed(2);
  return unit.isEmpty ? text : '$text $unit';
}

/// How the start of an order reads, and whether it is past or today — the
/// colour Odoo gives it.
class MoStartLabel {
  final String text;

  /// Days from today to the start: negative when it is past.
  final int days;

  const MoStartLabel(this.text, this.days);

  bool get isPast => days < 0;
  bool get isToday => days == 0;
}

/// The start date of an order as Odoo's list shows it (`remaining_days`):
/// Yesterday, Today, Tomorrow, `5 days ago`, `In 3 days`, or the date itself
/// beyond 99 days. [raw] is Odoo's UTC datetime string; null when it is empty.
MoStartLabel? moStartLabel(dynamic raw, {DateTime? now}) {
  if (raw is! String || raw.isEmpty) return null;
  final start = DateTime.tryParse('${raw}Z')?.toLocal();
  if (start == null) return null;

  final today = now ?? DateTime.now();
  // Calendar days, counted in UTC so a daylight-saving change in between
  // (a 23-hour day) does not lose one.
  final days = DateTime.utc(
    start.year,
    start.month,
    start.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;

  final String text;
  if (days == -1) {
    text = 'Yesterday';
  } else if (days == 0) {
    text = 'Today';
  } else if (days == 1) {
    text = 'Tomorrow';
  } else if (days.abs() > 99) {
    text = DateFormat('dd/MM/yyyy').format(start);
  } else if (days < 0) {
    text = '${-days} days ago';
  } else {
    text = 'In $days days';
  }
  return MoStartLabel(text, days);
}

/// How a component status reads: Odoo's colour for it.
enum MoAvailabilityTone { success, warning, danger }

/// The *Component Status* of an order, as Odoo's form shows it
/// (`components_availability`), or null when Odoo does not show it.
///
/// Odoo computes it only for confirmed and in-progress orders (the field is
/// hidden for every other state; a done order has `false`, which the form used
/// to read as "Not Available"). The text is Odoo's own: *Available*, *Not
/// Available*, or *Exp 12/03/2026* when the components are expected — e.g.
/// from a child MO.
({String text, MoAvailabilityTone tone})? moComponentStatus(
  Map<dynamic, dynamic> mo,
) {
  if (!const {'confirmed', 'progress'}.contains(mo['state'])) return null;
  final text = mo['components_availability'];
  if (text is! String || text.isEmpty) return null;

  // Odoo's decorations, in its order.
  final reserved = mo['reservation_state'] == 'assigned';
  final state = mo['components_availability_state'];
  final tone = reserved || state == 'available'
      ? MoAvailabilityTone.success
      : (state == 'late' || state == 'unavailable')
      ? MoAvailabilityTone.danger
      : MoAvailabilityTone.warning;
  return (text: text, tone: tone);
}

/// One of the links at the top of Odoo's order form (its stat buttons).
class MoRelatedLink {
  /// Stable key: `children`, `sources`, `backorders`, `unbuilds`, `scraps`.
  final String key;
  final String label;
  final int count;

  /// The `mrp.production` button listing the orders, for the three links that
  /// open orders; null for unbuilds and scraps.
  final String? method;

  const MoRelatedLink(this.key, this.label, this.count, {this.method});
}

/// The links Odoo's form shows for [mo], each only when Odoo shows it: Child
/// MO, Source MO, Backorders (only once there are two orders — the order and
/// a backorder), Unbuilds, Scraps.
///
/// Odoo 20 counts the children of the children too
/// (`mrp_production_all_child_count`, `action_view_mrp_production_all_childs`);
/// earlier versions count the direct ones.
List<MoRelatedLink> moRelatedLinks(Map<dynamic, dynamic> mo) {
  int count(String field) {
    final value = mo[field];
    return value is num ? value.toInt() : 0;
  }

  final allChildren = mo.containsKey('mrp_production_all_child_count');
  final children = count(
    allChildren
        ? 'mrp_production_all_child_count'
        : 'mrp_production_child_count',
  );
  final sources = count('mrp_production_source_count');
  final backorders = count('mrp_production_backorder_count');
  final unbuilds = count('unbuild_count');
  final scraps = count('scrap_count');

  return [
    if (children > 0)
      MoRelatedLink(
        'children',
        'Child MO',
        children,
        method: allChildren
            ? 'action_view_mrp_production_all_childs'
            : 'action_view_mrp_production_childs',
      ),
    if (sources > 0)
      MoRelatedLink(
        'sources',
        'Source MO',
        sources,
        method: 'action_view_mrp_production_sources',
      ),
    if (backorders >= 2)
      MoRelatedLink(
        'backorders',
        'Backorders',
        backorders,
        method: 'action_view_mrp_production_backorders',
      ),
    if (unbuilds > 0) MoRelatedLink('unbuilds', 'Unbuilds', unbuilds),
    if (scraps > 0) MoRelatedLink('scraps', 'Scraps', scraps),
  ];
}

/// The order's *Source* (`origin`): the sale order, parent MO or reorder rule
/// that created it. Empty when it has none.
String moSource(Map<dynamic, dynamic> mo) {
  final origin = mo['origin'];
  return origin is String ? origin.trim() : '';
}

/// How much of [mo] is still to produce, in its unit: what *Produce* offers by
/// default.
double moRemainingQuantity(Map<dynamic, dynamic> mo) {
  final planned = mo['product_qty'];
  final produced = mo['qty_produced'];
  final remaining =
      (planned is num ? planned.toDouble() : 0.0) -
      (produced is num ? produced.toDouble() : 0.0);
  return remaining > 0 ? remaining : 0.0;
}

/// Whether the form offers producing [mo] now: Odoo's *Produce* buttons show
/// on confirmed, in-progress and to-close orders.
bool moCanProduce(Map<dynamic, dynamic> mo) =>
    const {'confirmed', 'progress', 'to_close'}.contains(mo['state']);

/// The quantity being produced out of the order, as Odoo's form shows it:
/// `4.00 / 10.00 Units`.
String moProducingText(Map<dynamic, dynamic> mo) {
  final producing = mo['qty_producing'];
  final value = producing is num ? producing : 0;
  return '${value.toStringAsFixed(2)} / ${moQuantityText(mo['product_qty'], mo)}';
}

/// Odoo's name for the produce button (`_compute_show_produce`): *Produce
/// All* while nothing or everything is being produced, *Produce* for a part
/// — which then asks whether to create a backorder for the rest.
String moProduceLabel(Map<dynamic, dynamic> mo) {
  final producing = mo['qty_producing'];
  final planned = mo['product_qty'];
  final qty = producing is num ? producing.toDouble() : 0.0;
  final all = planned is num ? planned.toDouble() : 0.0;
  return qty == 0 || (qty - all).abs() < 1e-9 ? 'Produce All' : 'Produce';
}
