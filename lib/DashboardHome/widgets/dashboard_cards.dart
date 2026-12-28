import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../globals.dart';
import '../../shared/widgets/skeleton.dart';
import '../bloc/dashboard_state.dart';
import '../model/dashboard_models.dart';

/// `12,345` — a count with thousands separators.
String formatCount(int value) {
  final digits = value.abs().toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(',');
    grouped.write(digits[i]);
  }
  return value < 0 ? '-$grouped' : grouped.toString();
}

/// The look every dashboard card shares: the surface, border and shadow of the
/// list cards, so the dashboard reads as part of the same app.
BoxDecoration dashboardCardDecoration(
  BuildContext context, {
  double radius = 16,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    color: isDark ? Colors.grey[850] : Colors.white,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
      width: 0.5,
    ),
    boxShadow: [
      BoxShadow(
        color: const Color(0xFF000000).withValues(alpha: 0.05),
        offset: const Offset(0, 6),
        blurRadius: 16,
        spreadRadius: 2,
      ),
    ],
  );
}

/// The heading of a group of cards, with an optional action at its right end
/// ("View all").
class DashboardSectionTitle extends StatelessWidget {
  final String title;

  /// The first heading sits right under the greeting, which has its own margin.
  final bool first;

  /// The text of the action at the end of the row; shown only with [onAction].
  final String? actionLabel;
  final VoidCallback? onAction;

  const DashboardSectionTitle(
    this.title, {
    super.key,
    this.first = false,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final action = onAction;
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 24, bottom: 16),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF1A1A1A),
                ),
              ),
            ),
          ),
          if (action != null)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: action,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  actionLabel ?? 'View all',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppStyle.primaryColor,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One number of the dashboard as a card: what it counts, how many, and where
/// tapping it goes.
///
/// It is honest about every state it can be in. Loading — the first time or a
/// refresh — it is one solid block the size of the real card. Loaded, it is the
/// number and opens the list. Failed
/// with nothing to show, it says so and a tap asks again. Failed but holding an
/// older number, it keeps showing it with a marker that it may be out of date —
/// a pull to refresh with no signal must not blank the screen.
class DashboardStatCard extends StatelessWidget {
  final DashboardMetric metric;
  final MetricValue value;
  final VoidCallback onOpen;
  final VoidCallback onRetry;

  const DashboardStatCard({
    super.key,
    required this.metric,
    required this.value,
    required this.onOpen,
    required this.onRetry,
  });

  static const double minHeight = 118;

  /// Corner radius, as the Sales dashboard cards.
  static const double radius = 12;

  /// The height of the loading block: a card whose title and hint take two
  /// lines each.
  static const double skeletonHeight = 130;

  @override
  Widget build(BuildContext context) {
    // Whenever it is being asked for — even over a number it already has.
    if (value.loading) return const _StatCardSkeleton();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final count = value.value;
    final failed = value.isFailed;
    final muted = isDark ? Colors.white60 : Colors.black54;

    final hint = failed
        ? 'Could not load. Tap to retry.'
        : metric.hint.replaceAll('\n', ' ');

    final accent = failed ? Colors.red : metric.color;

    final label = failed
        ? '${metric.title}: could not be loaded. Double tap to retry.'
        : '${metric.title}: ${count ?? 0}. ${metric.hint.replaceAll('\n', ' ')}'
              '${value.isStale ? '. May be out of date.' : ''}';

    // As the cards of the mobo Sales dashboard: the number, the title and a
    // line of hint on the left, the tinted icon on the right.
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[850] : Colors.white,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.15)
                  : accent.withValues(alpha: 0.08),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(radius),
            onTap: value.loading ? null : (failed ? onRetry : onOpen),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: minHeight),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              failed ? '–' : formatCount(count ?? 0),
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                // A zero is a number like any other: only the
                                // dash of a failed card is muted.
                                color: failed
                                    ? muted
                                    : (isDark ? Colors.white : Colors.black87),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  metric.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: isDark
                                        ? Colors.grey[300]
                                        : Colors.grey[700],
                                  ),
                                ),
                              ),
                              if (value.isStale) ...[
                                const SizedBox(width: 4),
                                const Icon(
                                  HugeIcons.strokeRoundedWifiOff01,
                                  size: 14,
                                  color: Colors.amber,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            hint,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: failed
                                  ? Colors.red
                                  : (isDark
                                        ? Colors.grey[400]
                                        : Colors.grey[600]),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: isDark ? 0.18 : 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        failed ? HugeIcons.strokeRoundedRefresh : metric.icon,
                        size: 20,
                        color: accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The loading stand-in of [DashboardStatCard]: one solid block of about its
/// size, shimmering as a whole.
class _StatCardSkeleton extends StatelessWidget {
  const _StatCardSkeleton();

  @override
  Widget build(BuildContext context) => const SkeletonCard(
    radius: DashboardStatCard.radius,
    height: DashboardStatCard.skeletonHeight,
  );
}

/// A section's cards, two to a row, every row as tall as its tallest card.
class DashboardCardRows extends StatelessWidget {
  final List<DashboardMetric> metrics;
  final DashboardState state;
  final ValueChanged<DashboardMetric> onOpen;
  final ValueChanged<DashboardMetric> onRetry;

  const DashboardCardRows({
    super.key,
    required this.metrics,
    required this.state,
    required this.onOpen,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    Widget cardFor(DashboardMetric metric) => DashboardStatCard(
      metric: metric,
      value: state.valueOf(metric),
      onOpen: () => onOpen(metric),
      onRetry: () => onRetry(metric),
    );

    return Column(
      children: [
        for (var i = 0; i < metrics.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 16),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cardFor(metrics[i])),
                const SizedBox(width: 16),
                // An odd card out keeps the width of the others.
                Expanded(
                  child: i + 1 < metrics.length
                      ? cardFor(metrics[i + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
