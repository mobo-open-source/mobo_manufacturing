import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:mobo_manufacturing_app/globals.dart';
import '../model/work_order.dart';
import '../service/work_order_state_labels.dart';
import '../../shared/widgets/mobo/mobo_list_card.dart';
import '../../shared/widgets/mobo/mobo_loader.dart';
import '../../shared/widgets/mobo/mobo_theme.dart';

/// Compact list tile widget for displaying a single Work Order in list views.
///
/// Shows:
/// - Operation name + Work Center
/// - Product & Quantity
/// - Expected vs Real Duration
/// - Status badge with color-coded meaning
/// - Action buttons: Start / Pause / Done (conditionally shown)
///
/// Features:
/// - Dark/light mode support
/// - Loading indicators during start/pause/done actions
/// - Real-time elapsed duration display (passed from provider/timer)
class WorkOrderListTile extends StatelessWidget {
  /// The work order data to display
  final WorkOrder workOrder;

  /// Whether this work order is currently blocked (productivity loss active)
  final bool isBlocked;

  /// Whether the work order timer is currently running
  final bool isStarted;

  /// Current real elapsed duration (live value from timer manager)
  final Duration realDuration;

  final Function()? onStart;
  final Function()? onPause;
  final Function()? onDone;
  final Function()? onBlock;
  final Function()? onUnblock;
  final bool isLoading;
  final bool isDoneLoading;

  /// True while a block/unblock request for this work order is in flight —
  /// shows a small spinner in place of the popup menu instead of leaving no
  /// visible feedback until the list silently refreshes.
  final bool isBlockActionLoading;

  /// The server's own work order `state` is the status to show (Odoo 19+,
  /// where it can itself be 'blocked'). Then the work center's Block/Unblock
  /// ([isBlocked]) only drives the menu and must not repaint the badge —
  /// otherwise every work order on a blocked work center reads "Blocked".
  final bool statusIsAuthoritative;

  const WorkOrderListTile({
    super.key,
    required this.workOrder,
    required this.isBlocked,
    this.statusIsAuthoritative = false,
    required this.realDuration,
    this.isStarted = false,
    this.onStart,
    this.onPause,
    this.onDone,
    this.onBlock,
    this.onUnblock,
    this.isLoading = false,
    this.isDoneLoading = false,
    this.isBlockActionLoading = false,
  });

  /// Formats Duration into compact HH:mm:ss or mm:ss string
  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes % 60;
    final seconds = duration.inSeconds % 60;

    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:'
          '${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    } else if (minutes > 0) {
      return '${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    } else {
      return '00:${seconds.toString().padLeft(2, '0')}';
    }
  }

  /// The badge reads "Blocked" only for an operation still in play; [isBlocked]
  /// itself stays true for a finished one, as the Block/Unblock menu needs it.
  bool get _showsBlockedStatus => isBlocked && !workOrder.isFinished;

  /// The work order's own state is 'blocked' (queued behind another work
  /// order) while its work center is running — Odoo 19+ only.
  bool get _waitingForOtherWorkOrder =>
      statusIsAuthoritative &&
      !isBlocked &&
      workOrder.status.toLowerCase() == 'blocked';

  /// Work can be started on it: not finished, and its MO is not a draft.
  bool get _canWork => !workOrder.isFinished && !workOrder.isOfDraftOrder;

  /// Returns color for status badge based on work order state
  ///
  /// [isBlocked] (the work center's own `working_state`) wins over `status`
  /// for an operation still in play — on 17/18 `status` never becomes
  /// 'blocked' at all, so without this override the badge would show
  /// "Ready"/"In Progress" while the work center was actually stopped. A
  /// finished or cancelled operation keeps its own Done/Cancelled.
  Color getStatusColor() {
    if (_showsBlockedStatus) return StatusColors.red;
    switch (workOrder.status.toLowerCase()) {
      case 'pending':
        return StatusColors.grey;
      case 'waiting':
        return StatusColors.orange;
      case 'blocked':
        return StatusColors.red;
      case 'ready':
      case 'done':
        return StatusColors.green;
      case 'progress':
        return StatusColors.blue;
      case 'cancel':
        return StatusColors.red;
      default:
        return StatusColors.grey;
    }
  }

  /// Returns human-readable status text (overrides raw Odoo state)
  String getStatusText() {
    if (_showsBlockedStatus) {
      return WorkOrderStateLabels.text('blocked', 'Blocked');
    }
    final String fallback;
    switch (workOrder.status.toLowerCase()) {
      case 'pending':
        fallback = 'Waiting for another WO';
      case 'waiting':
        fallback = 'Waiting for Components';
      case 'blocked':
        fallback = 'Blocked';
      case 'ready':
        fallback = 'Ready';
      case 'progress':
        fallback = 'In Progress';
      case 'done':
        fallback = 'Finished';
      case 'cancel':
        fallback = 'Cancelled';
      default:
        fallback = workOrder.status.toUpperCase();
    }
    // The server's own name for the state: "To Do", not "Ready", on Odoo 19/20.
    return WorkOrderStateLabels.text(workOrder.status, fallback);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final statusColor = getStatusColor();
    final statusText = getStatusText();

    return MoboListCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoboListCardHeader(
            title: "Operation: ${workOrder.operation}",
            badges: [StatusColors.buildStatusBadge(statusText, statusColor)],
            menu: !_canWork
                ? null
                : isBlockActionLoading
                ? const SizedBox(width: 20, height: 20, child: MoboLoader())
                : _buildBlockMenu(context, isDark),
          ),
          const SizedBox(height: 6),
          Text(
            'Work center : ${workOrder.workCenter}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MoboListText.meta(
              isDark,
            ).copyWith(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 14),

          // Product and quantity, each a label over its value.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 1,
                child: _field(isDark, 'Product', workOrder.product),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 1,
                child: _field(
                  isDark,
                  'Quantity',
                  '${workOrder.quantity} Units',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const _DashedDivider(),
          const SizedBox(height: 12),

          // Expected and real duration, in the same two columns.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 1,
                child: _field(
                  isDark,
                  'Expected Duration',
                  workOrder.formattedExpectedDuration,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 1,
                child: _field(
                  isDark,
                  'Real Duration',
                  _formatDuration(realDuration),
                ),
              ),
            ],
          ),

          // Action buttons
          if (_canWork) ...[
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (!isStarted)
                  _filledButton(
                    label: 'Start',
                    icon: Icons.play_arrow_rounded,
                    busy: isLoading,
                    onPressed: isLoading ? null : onStart,
                  )
                else ...[
                  _outlinedButton(
                    label: 'Pause',
                    busy: isLoading && !isDoneLoading,
                    onPressed: isLoading ? null : onPause,
                  ),
                  const SizedBox(width: 8),
                  _filledButton(
                    label: 'Done',
                    busy: isDoneLoading,
                    onPressed: isLoading ? null : onDone,
                  ),
                ],
              ],
            ),
          ] else if (workOrder.isOfDraftOrder) ...[
            const SizedBox(height: 12),
            // Odoo shows no timer on a work order of a draft MO.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: StatusColors.warningFill(isDark),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: StatusColors.warningBorder(isDark)),
              ),
              child: Row(
                children: [
                  Icon(
                    HugeIcons.strokeRoundedAlert02,
                    size: 18,
                    color: StatusColors.warningText(isDark),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Confirm the manufacturing order to start work.',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: StatusColors.warningText(isDark),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Buttons keep this size while their request runs, so the card does not
  /// jump when the label gives way to the loader.
  static const Size _buttonSize = Size(104, 40);

  /// A grey label over its value.
  Widget _field(bool isDark, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: MoboListText.meta(isDark)),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
      ],
    );
  }

  /// A filled Mobo button. While [busy] it stays Mobo with the white loader in
  /// place of its label, at the same size.
  Widget _filledButton({
    required String label,
    IconData? icon,
    required bool busy,
    required VoidCallback? onPressed,
  }) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        elevation: 0,
        minimumSize: _buttonSize,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        backgroundColor: AppStyle.primaryColor,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppStyle.primaryColor,
        disabledForegroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: busy
          ? LoadingAnimationWidget.staggeredDotsWave(
              color: Colors.white,
              size: 22,
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 20, color: Colors.white),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
    );
  }

  /// The outlined Mobo button (Pause), with a Mobo loader while [busy].
  Widget _outlinedButton({
    required String label,
    required bool busy,
    required VoidCallback? onPressed,
  }) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: _buttonSize,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        foregroundColor: AppStyle.primaryColor,
        disabledForegroundColor: AppStyle.primaryColor,
        side: const BorderSide(color: AppStyle.primaryColor, width: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: busy
          ? LoadingAnimationWidget.staggeredDotsWave(
              color: AppStyle.primaryColor,
              size: 22,
            )
          : Text(
              label,
              style: const TextStyle(
                color: AppStyle.primaryColor,
                fontWeight: FontWeight.bold,
              ),
            ),
    );
  }

  /// Builds the Block/Unblock menu (right end of the header row, like the
  /// MO detail page's own work order card) — Odoo's real feature: it stops
  /// the whole work center, not just this operation, with a reason wizard
  /// on Block and an immediate call on Unblock.
  Widget _buildBlockMenu(BuildContext context, bool isDark) {
    // The Material 3 IconButton inside PopupMenuButton still claims a 48x48
    // minimum tap target even with padding zeroed and
    // materialTapTargetSize shrunk — both only fully apply to Material 2.
    // The SizedBox below forces the actual render box down to the icon's
    // own size, which is what removes the gap before the card's edge and
    // before the status badge next to it.
    return SizedBox(
      width: 32,
      height: 32,
      child: Theme(
        data: Theme.of(
          context,
        ).copyWith(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
        child: PopupMenuButton<String>(
          padding: EdgeInsets.zero,
          icon: Icon(
            Icons.more_vert,
            size: 20,
            color: isDark ? Colors.white : Colors.black87,
          ),
          position: PopupMenuPosition.under,
          color: isDark ? Colors.grey[900] : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          itemBuilder: (context) => [
            // A work order queued behind another (state 'blocked', Odoo 19+)
            // also reads Blocked, so it gets Unblock too.
            if (isBlocked || _waitingForOtherWorkOrder)
              PopupMenuItem(
                value: 'unblock',
                child: Row(
                  children: [
                    Icon(
                      Icons.lock_open_rounded,
                      size: 20,
                      color: isDark ? Colors.white : Colors.black54,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Unblock',
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    ),
                  ],
                ),
              )
            else
              PopupMenuItem(
                value: 'block',
                child: Row(
                  children: [
                    const Icon(
                      Icons.block_rounded,
                      size: 20,
                      color: Colors.red,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Block',
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          onSelected: (value) {
            if (value == 'block') {
              onBlock?.call();
            } else {
              onUnblock?.call();
            }
          },
        ),
      ),
    );
  }
}

/// A grey dashed rule across the card, between the product and the durations.
class _DashedDivider extends StatelessWidget {
  const _DashedDivider();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 1,
      width: double.infinity,
      child: CustomPaint(
        painter: _DashPainter(
          isDark ? Colors.grey.shade700 : Colors.grey.shade300,
        ),
      ),
    );
  }
}

class _DashPainter extends CustomPainter {
  final Color color;

  const _DashPainter(this.color);

  static const double _dash = 5;
  static const double _gap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += _dash + _gap) {
      final end = x + _dash < size.width ? x + _dash : size.width;
      canvas.drawLine(Offset(x, 0.5), Offset(end, 0.5), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}
