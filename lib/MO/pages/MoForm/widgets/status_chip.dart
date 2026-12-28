import 'package:flutter/material.dart';
import '../../../../WorkOrders/service/work_order_state_labels.dart';
import 'mo_table_card.dart';
import '../../../services/mo_display.dart';

/// Builds a status indicator chip for **work order** (WO) states.
///
/// Displays a colored pill with descriptive text based on the work order status.
/// Common statuses include: pending, waiting, ready, progress, done, cancel.
/// Odoo 19 replaced `pending` and `waiting` with a single `blocked`.
///
/// Used primarily in tables/lists showing work orders (e.g., material table in overview).
///
/// @param status The raw status string from Odoo (e.g. 'progress', 'done')
/// @param isDark Whether dark theme is active (affects background/text contrast)
Widget buildStatusChip(String? status, isDark) {
  String statusText = '';
  Color statusColor = Colors.grey;

  // ─── Map status to display text and color ───────────────────────────────
  switch ((status ?? '').toLowerCase()) {
    case 'blocked':
      statusText = 'Blocked';
      statusColor = Colors.amber;
      break;
    case 'pending':
      statusText = 'Waiting for another WO';
      statusColor = Colors.teal;
      break;
    case 'waiting':
      statusText = 'Waiting for Components';
      statusColor = Colors.amber;
      break;
    case 'ready':
      statusText = 'Ready';
      statusColor = Colors.blue;
      break;
    case 'progress':
      statusText = 'In Progress';
      statusColor = Colors.orange;
      break;
    case 'done':
      statusText = 'Finished';
      statusColor = Colors.green;
      break;
    case 'cancel':
      statusText = 'Cancelled';
      statusColor = Colors.redAccent;
      break;
    default:
      statusText = (status ?? 'UNKNOWN').toUpperCase();
      statusColor = Colors.grey;
  }

  // The server's own name for the state ("To Do", not "Ready", on Odoo 19/20).
  statusText = WorkOrderStateLabels.text(status, statusText);

  return buildStatusPill(statusText, statusColor, isDark);
}

/// Label and colour of a work order state on the MO form's Operations tab.
///
/// `mrp.workorder.state` is pending / waiting / ready / progress / done / cancel
/// on Odoo 17 and 18, and blocked / ready / progress / done / cancel from 19
/// (the first two were merged into `blocked`).
({String text, Color color}) workOrderStateStyle(String status) {
  final style = _workOrderStateStyle(status);
  // The server's own name for the state ("To Do", not "Ready", on Odoo 19/20).
  return (
    text: WorkOrderStateLabels.text(status, style.text),
    color: style.color,
  );
}

({String text, Color color}) _workOrderStateStyle(String status) {
  switch (status.toLowerCase()) {
    case 'blocked':
      return (text: 'Blocked', color: Colors.amber);
    case 'pending':
      return (text: 'Waiting for another WO', color: Colors.teal);
    case 'waiting':
      return (text: 'Waiting for Components', color: Colors.amber);
    case 'ready':
      return (text: 'Ready', color: Colors.blue);
    case 'progress':
      return (text: 'In Progress', color: Colors.orange);
    case 'done':
      return (text: 'Done', color: Colors.green);
    case 'cancel':
      return (text: 'Cancelled', color: Colors.red);
    default:
      return (text: status.toUpperCase(), color: Colors.grey);
  }
}

/// Builds a status indicator chip for **Manufacturing Order (MRP)** states.
///
/// Displays a colored pill with standard MRP status text.
/// Common states include: draft, confirmed, progress, to_close, done, cancel.
///
/// Used mainly in header cards or summary sections of MO detail/overview pages.
///
/// @param status The raw state string from Odoo (e.g. 'confirmed', 'done')
/// @param isDark Whether dark theme is active (affects background/text contrast)
Widget buildStatusMrp(String? status, isDark) {
  String statusText = '';
  Color statusColor = Colors.grey;

  // ─── Map MRP state to display text and color ────────────────────────────
  switch ((status ?? '').toLowerCase()) {
    case 'draft':
      statusText = 'Draft';
      statusColor = moStateColor('draft');
      break;
    case 'confirmed':
      statusText = 'Confirmed';
      statusColor = moStateColor('confirmed');
      break;
    case 'progress':
      statusText = 'In Progress';
      statusColor = moStateColor('progress');
      break;
    case 'to_close':
      statusText = 'To Close';
      statusColor = moStateColor('to_close');
      break;
    case 'done':
      statusText = 'Done';
      statusColor = moStateColor('done');
      break;
    case 'cancel':
      statusText = 'Cancelled';
      statusColor = moStateColor('cancel');
      break;
    default:
      statusText = (status ?? 'UNKNOWN').toUpperCase();
      statusColor = Colors.grey;
  }

  return buildStatusPill(statusText, statusColor, isDark);
}
