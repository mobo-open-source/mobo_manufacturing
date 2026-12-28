import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../globals.dart';
import '../../shared/widgets/mobo/mobo_theme.dart' show StatusColors;
import '../../shared/widgets/skeleton.dart';
import '../model/dashboard_models.dart';
import 'dashboard_cards.dart';

/// Where each part of a work center card leads, as in Odoo's overview: the
/// button and the counts open the work orders of that center (the button the
/// ones to launch and in progress, each count its own), and an idle center's
/// button opens that center's work orders still to do.
abstract final class WorkCenterLinks {
  static DashboardLink workOrders(
    WorkCenterOverview center,
    List<String> filters,
  ) => DashboardLink(
    DashboardTab.workOrders,
    filters: filters,
    workCenterId: center.id,
  );

  /// The work orders still to do: Odoo's default filter for the list that
  /// "Plan Orders" opens (Ready, In Progress, Pending, Waiting — the work order
  /// list folds the last two into Blocked on a server that has no such states).
  static const List<String> toPlan = [
    'ready',
    'progress',
    'pending',
    'waiting',
  ];

  /// The main button: what is ready or running there; for an idle center, the
  /// work orders still to do at that same center.
  static DashboardLink button(WorkCenterOverview center) => center.total > 0
      ? workOrders(center, const ['ready', 'progress'])
      : workOrders(center, toPlan);

  static DashboardLink toLaunch(WorkCenterOverview center) =>
      workOrders(center, const ['ready']);

  static DashboardLink inProgress(WorkCenterOverview center) =>
      workOrders(center, const ['progress']);

  static DashboardLink late(WorkCenterOverview center) =>
      workOrders(center, const ['late']);
}

/// The work centers of the dashboard, one card each like Odoo's work center
/// overview: loading, failed, none, or the cards.
class DashboardWorkCenters extends StatelessWidget {
  final WorkCenterBoard board;
  final ValueChanged<DashboardLink> onOpen;
  final VoidCallback onRetry;

  const DashboardWorkCenters({
    super.key,
    required this.board,
    required this.onOpen,
    required this.onRetry,
  });

  /// About a card with its weekly chart, numbers and button; the block that
  /// stands in for one, so the list does not jump when the cards arrive.
  static const double skeletonHeight = 300;

  @override
  Widget build(BuildContext context) {
    final centers = board.centers;

    // Whenever it is being asked for, even with cards from before.
    if (board.loading) {
      final blocks = math.min(math.max(centers?.length ?? 2, 1), 3);
      return Column(
        children: [
          for (var i = 0; i < blocks; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            const SkeletonCard(radius: 16, height: skeletonHeight),
          ],
        ],
      );
    }

    if (centers == null) {
      return _Panel(
        child: _Failure(
          message: 'The work centers could not be loaded.',
          onRetry: onRetry,
        ),
      );
    }

    if (centers.isEmpty) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return _Panel(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                HugeIcons.strokeRoundedWorkflowSquare10,
                size: 30,
                color: isDark ? Colors.white38 : Colors.grey.shade500,
              ),
              const SizedBox(height: 12),
              Text(
                'No work centers',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  color: isDark ? Colors.white70 : Colors.grey.shade700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Your work centers will appear here',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white38 : Colors.grey.shade500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < centers.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          WorkCenterCard(center: centers[i], onOpen: onOpen),
        ],
        if (board.error != null) ...[
          const SizedBox(height: 12),
          _Panel(
            child: _Failure(
              message: 'Could not refresh the work centers.',
              onRetry: onRetry,
            ),
          ),
        ],
      ],
    );
  }
}

/// A card-shaped box for a message.
class _Panel extends StatelessWidget {
  final Widget child;

  const _Panel({required this.child});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: dashboardCardDecoration(context),
    child: child,
  );
}

class _Failure extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _Failure({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        const Icon(HugeIcons.strokeRoundedAlert02, color: Colors.red, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    );
  }
}

/// One work center: its name, the weekly load, a dashed line, then the OEE
/// (a bar and its percentage) beside the counts of what is to launch, in
/// progress and late, and the button to its work orders across the bottom.
class WorkCenterCard extends StatelessWidget {
  final WorkCenterOverview center;
  final ValueChanged<DashboardLink> onOpen;

  const WorkCenterCard({super.key, required this.center, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final graph = center.graph;
    final showOee = center.oee > 0;
    final showCounts = [
      center.ready,
      center.inProgress,
      center.late,
    ].any((count) => count > 0);

    final oee = _Oee(center: center);
    final counts = _Counts(center: center, onOpen: onOpen);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: dashboardCardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            center.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            // The chart cards' title (Analytics & Insights).
            style: TextStyle(
              fontSize: 16,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          if (graph != null) ...[
            const SizedBox(height: 12),
            WorkCenterLoadChart(graph: graph),
            const SizedBox(height: 8),
            const _DashedDivider(),
          ],
          if (showOee || showCounts) ...[
            const SizedBox(height: 12),
            // Side by side when both are there; either alone takes the row.
            if (showOee && showCounts)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: oee),
                  const SizedBox(width: 16),
                  Expanded(child: counts),
                ],
              )
            else if (showOee)
              oee
            else
              counts,
          ],
          const SizedBox(height: 16),
          _MainButton(
            center: center,
            onPressed: () => onOpen(WorkCenterLinks.button(center)),
          ),
        ],
      ),
    );
  }
}

/// A grey dashed rule across the card, between the chart and the numbers.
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
          isDark ? Colors.grey.shade600 : Colors.grey.shade400,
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
      canvas.drawLine(
        Offset(x, 0.5),
        Offset(math.min(x + _dash, size.width), 0.5),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// "OEE", a Mobo bar filled to it, and the percentage — red when it falls
/// short of the work center's target, green at or above it.
class _Oee extends StatelessWidget {
  final WorkCenterOverview center;

  const _Oee({required this.center});

  /// Below this the label, bar and percentage cannot share one line (a
  /// narrow phone, a large text size): the bar goes under the other two.
  static const double _inlineWidth = 150;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = Text('OEE', style: _countLabelStyle(isDark));
    final percent = Text(
      '${center.oee.round()}%',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: center.belowTarget ? StatusColors.red : StatusColors.green,
      ),
    );
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: LinearProgressIndicator(
        value: (center.oee / 100).clamp(0.0, 1.0),
        minHeight: 7,
        color: AppStyle.primaryColor,
        backgroundColor: isDark ? Colors.grey[700] : Colors.grey[300],
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          if (constraints.maxWidth >= _inlineWidth * scale) {
            return Row(
              children: [
                label,
                const SizedBox(width: 10),
                Expanded(child: bar),
                const SizedBox(width: 10),
                percent,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: label),
                  const SizedBox(width: 8),
                  percent,
                ],
              ),
              const SizedBox(height: 6),
              bar,
            ],
          );
        },
      ),
    );
  }
}

/// A count's grey label, and the OEE's.
TextStyle _countLabelStyle(bool isDark) => TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w500,
  color: isDark ? Colors.grey[400] : Colors.grey[600],
);

/// Odoo's status light: grey when nothing is in progress, green when work
/// orders are, red when the work center is blocked.
class WorkCenterStatusDot extends StatelessWidget {
  final WorkCenterState state;

  const WorkCenterStatusDot({super.key, required this.state});

  static Color colorOf(WorkCenterState state) => switch (state) {
    WorkCenterState.idle => Colors.grey,
    WorkCenterState.running => Colors.green,
    WorkCenterState.blocked => Colors.red,
  };

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: state.description,
      child: Semantics(
        label: state.description,
        child: Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: colorOf(state),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

/// "Work Orders" while there is work at the center, "Plan Orders" when there
/// is none: a full-width 48px button, filled Mobo with work to open, outlined
/// Mobo when there is only planning to offer.
class _MainButton extends StatelessWidget {
  final WorkCenterOverview center;
  final VoidCallback onPressed;

  const _MainButton({required this.center, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final hasWork = center.total > 0;

    final label = Text(
      hasWork ? 'Work Orders' : 'Plan Orders',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    const padding = EdgeInsets.symmetric(horizontal: 16);

    return SizedBox(
      height: 48,
      width: double.infinity,
      child: hasWork
          ? FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                backgroundColor: AppStyle.primaryColor,
                foregroundColor: Colors.white,
                padding: padding,
                shape: shape,
              ),
              child: label,
            )
          // Nothing yet, so only an offer to plan some: Odoo's amber button
          // here is an outlined one in Mobo.
          : OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppStyle.primaryColor,
                side: BorderSide(color: AppStyle.primaryColor, width: 1.5),
                padding: padding,
                shape: shape,
              ),
              child: label,
            ),
    );
  }
}

/// To Launch, In Progress, Late — each only when there is something, as in
/// Odoo — a grey label and its count; each opens its own work orders.
class _Counts extends StatelessWidget {
  final WorkCenterOverview center;
  final ValueChanged<DashboardLink> onOpen;

  const _Counts({required this.center, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (center.ready > 0)
          _CountRow(
            label: 'To Launch',
            count: center.ready,
            onTap: () => onOpen(WorkCenterLinks.toLaunch(center)),
          ),
        if (center.inProgress > 0)
          _CountRow(
            label: 'In Progress',
            count: center.inProgress,
            onTap: () => onOpen(WorkCenterLinks.inProgress(center)),
          ),
        if (center.late > 0)
          _CountRow(
            label: 'Late',
            count: center.late,
            onTap: () => onOpen(WorkCenterLinks.late(center)),
          ),
      ],
    );
  }
}

class _CountRow extends StatelessWidget {
  final String label;
  final int count;
  final VoidCallback onTap;

  const _CountRow({
    required this.label,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      button: true,
      label: '$label: $count',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _countLabelStyle(isDark),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatCount(count),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF1A1A1A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The weekly load of a work center: a bar per week of the hours planned, red
/// beyond what a week holds, against a dashed line for that capacity.
class WorkCenterLoadChart extends StatelessWidget {
  final WorkCenterLoadGraph graph;

  const WorkCenterLoadChart({super.key, required this.graph});

  static const double height = 112;

  static bool _isThisWeek(String label) =>
      label.trim().toLowerCase() == 'this week';
  static const Color loadColor = Colors.blue;
  static const Color excessColor = Colors.red;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final top = math.max(graph.limit, graph.peak);
    final maxY = top <= 0 ? 1.0 : top * 1.2;
    final muted = isDark ? Colors.white54 : Colors.black54;

    const hidden = AxisTitles(sideTitles: SideTitles(showTitles: false));

    return SizedBox(
      height: height,
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceAround,
          minY: 0,
          maxY: maxY,
          barTouchData: BarTouchData(enabled: false),
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            leftTitles: hidden,
            topTitles: hidden,
            rightTitles: hidden,
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                getTitlesWidget: (value, meta) {
                  final week = value.toInt();
                  if (week < 0 || week >= graph.labels.length) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      // The current week stands out, bold and dark.
                      child: Text(
                        graph.labels[week],
                        style: _isThisWeek(graph.labels[week])
                            ? TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white : Colors.black87,
                              )
                            : TextStyle(fontSize: 11, color: muted),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          extraLinesData: graph.limit > 0
              ? ExtraLinesData(
                  horizontalLines: [
                    HorizontalLine(
                      y: graph.limit,
                      color: muted,
                      strokeWidth: 1,
                      dashArray: const [4, 4],
                    ),
                  ],
                )
              : null,
          barGroups: [
            for (var week = 0; week < graph.labels.length; week++)
              BarChartGroupData(
                x: week,
                barRods: [
                  BarChartRodData(
                    toY: graph.load[week] + graph.excess[week],
                    width: 14,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(3),
                    ),
                    rodStackItems: [
                      BarChartRodStackItem(0, graph.load[week], loadColor),
                      BarChartRodStackItem(
                        graph.load[week],
                        graph.load[week] + graph.excess[week],
                        excessColor,
                      ),
                    ],
                  ),
                ],
              ),
          ],
        ),
        swapAnimationDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
      ),
    );
  }
}
