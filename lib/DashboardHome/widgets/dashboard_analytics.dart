import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../BoM/model/bom_models.dart' show formatQuantity;
import '../../globals.dart';
import '../../shared/widgets/skeleton.dart';
import '../model/dashboard_models.dart';
import 'dashboard_cards.dart';

/// The charts of the dashboard: what was produced each day of the last week,
/// and the products produced the most over the last month.
///
/// Loading, failed, or the two charts; a period with nothing produced draws
/// each chart's own empty message instead of an empty axis.
class DashboardAnalytics extends StatelessWidget {
  final AnalyticsBoard board;
  final VoidCallback onRetry;

  const DashboardAnalytics({
    super.key,
    required this.board,
    required this.onRetry,
  });

  /// Height of a chart card, as in the sales dashboard.
  static const double chartHeight = 250;

  @override
  Widget build(BuildContext context) {
    final analytics = board.analytics;

    // Whenever it is being asked for, even with charts from before.
    if (board.loading) {
      return const Column(
        children: [
          SkeletonCard(radius: 16, height: chartHeight),
          SizedBox(height: 16),
          SkeletonCard(radius: 16, height: chartHeight),
        ],
      );
    }

    if (analytics == null) {
      return _ChartFailure(
        message: 'The charts could not be loaded.',
        onRetry: onRetry,
      );
    }

    return Column(
      children: [
        ProductionTrendChart(days: analytics.trend),
        const SizedBox(height: 16),
        TopProductsChart(products: analytics.topProducts),
        if (board.error != null) ...[
          const SizedBox(height: 12),
          _ChartFailure(
            message: 'Could not refresh the charts.',
            onRetry: onRetry,
          ),
        ],
      ],
    );
  }
}

/// A chart's card: its title, an optional note at the right, and the chart.
class _ChartCard extends StatelessWidget {
  final String title;
  final String? note;
  final Widget child;

  const _ChartCard({required this.title, required this.child, this.note});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final noteText = note;

    return Container(
      width: double.infinity,
      height: DashboardAnalytics.chartHeight,
      padding: const EdgeInsets.all(16),
      decoration: dashboardCardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              if (noteText != null) ...[
                const SizedBox(width: 8),
                Text(
                  noteText,
                  style: TextStyle(
                    fontSize: 11,
                    fontStyle: FontStyle.italic,
                    color: Colors.grey.shade500,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _ChartEmpty extends StatelessWidget {
  final IconData icon;
  final String message;

  const _ChartEmpty({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 32,
            color: isDark ? Colors.grey.shade600 : Colors.grey.shade400,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartFailure extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ChartFailure({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: dashboardCardDecoration(context),
      child: Row(
        children: [
          const Icon(
            HugeIcons.strokeRoundedAlert02,
            color: Colors.red,
            size: 20,
          ),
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
      ),
    );
  }
}

// ───────────────────────────── shared drawing ─────────────────────────────

const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// `Oct 12`.
String _dayLabel(DateTime day) => '${_months[day.month - 1]} ${day.day}';

/// A tick of the value axis: `0`, `4.8`, `15`, `1.5K`.
String _axisLabel(double value) {
  if (value >= 1000000) return '${formatQuantity(value / 1000000)}M';
  if (value >= 1000) return '${formatQuantity(value / 1000)}K';
  return formatQuantity(double.parse(value.toStringAsFixed(2)));
}

/// The top of the value axis and the distance between its four gridlines, for a
/// peak of [peak]: round numbers (1, 2, 2.5, 5 times a power of ten) rather
/// than a fifth of whatever the data happens to reach.
({double max, double step}) _valueAxis(double peak) {
  if (peak <= 0) return (max: 4, step: 1);

  final raw = peak / 4;
  final magnitude = math
      .pow(10, (math.log(raw) / math.ln10).floor())
      .toDouble();
  final fraction = raw / magnitude;
  final nice = fraction <= 1
      ? 1
      : fraction <= 2
      ? 2
      : fraction <= 2.5
      ? 2.5
      : fraction <= 5
      ? 5
      : 10;
  final step = nice * magnitude;
  return (max: step * 4, step: step);
}

FlGridData _grid(bool isDark, double step) => FlGridData(
  show: true,
  drawVerticalLine: false,
  horizontalInterval: step,
  getDrawingHorizontalLine: (value) => FlLine(
    color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
    strokeWidth: 1,
    dashArray: const [5, 5],
  ),
);

Widget _valueTitle(double value, bool isDark) => Text(
  _axisLabel(value),
  textAlign: TextAlign.left,
  style: TextStyle(
    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
    fontWeight: FontWeight.bold,
    fontSize: 10,
  ),
);

TextStyle _axisStyle(bool isDark) => TextStyle(
  color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
  fontWeight: FontWeight.bold,
  fontSize: 10,
);

const AxisTitles _hiddenTitles = AxisTitles(
  sideTitles: SideTitles(showTitles: false),
);

// ───────────────────────────── production trend ─────────────────────────────

/// The quantity produced each day, as a line.
class ProductionTrendChart extends StatelessWidget {
  final List<DailyProduction> days;

  const ProductionTrendChart({super.key, required this.days});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const color = AppStyle.primaryColor;
    final hasData = days.any((day) => day.quantity > 0);

    return _ChartCard(
      title: 'Production Trend',
      note: 'Last ${ProductionAnalytics.trendDays} days',
      child: !hasData
          ? const _ChartEmpty(
              icon: HugeIcons.strokeRoundedAnalytics01,
              message: 'Nothing produced in the last 7 days',
            )
          : Padding(
              padding: const EdgeInsets.only(right: 12),
              child: LineChart(_data(isDark, color)),
            ),
    );
  }

  LineChartData _data(bool isDark, Color color) {
    final peak = days.fold<double>(0, (most, d) => math.max(most, d.quantity));
    final axis = _valueAxis(peak);

    return LineChartData(
      minX: 0,
      maxX: (days.length - 1).toDouble(),
      minY: 0,
      maxY: axis.max,
      gridData: _grid(isDark, axis.step),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        topTitles: _hiddenTitles,
        rightTitles: _hiddenTitles,
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 36,
            interval: axis.step,
            getTitlesWidget: (value, meta) => _valueTitle(value, isDark),
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 30,
            interval: 1,
            getTitlesWidget: (value, meta) {
              final index = value.toInt();
              if (index < 0 || index >= days.length || value != index) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _dayLabel(days[index].day),
                    style: _axisStyle(isDark),
                  ),
                ),
              );
            },
          ),
        ),
      ),
      lineBarsData: [
        LineChartBarData(
          spots: [
            for (var i = 0; i < days.length; i++)
              FlSpot(i.toDouble(), days[i].quantity),
          ],
          isCurved: true,
          preventCurveOverShooting: true,
          color: color,
          barWidth: 3,
          isStrokeCapRound: true,
          dotData: const FlDotData(show: true),
          belowBarData: BarAreaData(
            show: true,
            color: color.withValues(alpha: 0.1),
          ),
        ),
      ],
      lineTouchData: LineTouchData(
        touchTooltipData: LineTouchTooltipData(
          getTooltipColor: (spot) =>
              isDark ? Colors.grey.shade800 : Colors.white,
          getTooltipItems: (spots) => [
            for (final spot in spots)
              if (spot.x.toInt() case final index
                  when index >= 0 && index < days.length)
                LineTooltipItem(
                  '${_dayLabel(days[index].day)}\n',
                  TextStyle(
                    color: isDark ? Colors.white : Colors.black,
                    fontWeight: FontWeight.bold,
                  ),
                  children: [
                    TextSpan(
                      text: formatQuantity(
                        double.parse(days[index].quantity.toStringAsFixed(2)),
                      ),
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    TextSpan(
                      text: '\n${_orders(days[index].orders)}',
                      style: TextStyle(
                        color: isDark
                            ? Colors.grey.shade400
                            : Colors.grey.shade600,
                        fontSize: 12,
                        fontWeight: FontWeight.normal,
                      ),
                    ),
                  ],
                ),
          ],
        ),
      ),
    );
  }
}

String _orders(int count) => count == 1 ? '1 order' : '$count orders';

// ───────────────────────────── top products ─────────────────────────────

/// The products produced the most, as bars.
class TopProductsChart extends StatelessWidget {
  final List<ProductProduction> products;

  const TopProductsChart({super.key, required this.products});

  /// The name without Odoo's `[CODE]` prefix, short enough for under a bar.
  static String shortName(String name) {
    final bare = name.replaceFirst(RegExp(r'^\[[^\]]*\]\s*'), '');
    final text = bare.isEmpty ? name : bare;
    return text.length > 8 ? '${text.substring(0, 6)}..' : text;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const color = AppStyle.primaryColor;

    return _ChartCard(
      title: 'Top Products',
      note: products.isEmpty ? null : 'Tap bars for details',
      child: products.isEmpty
          ? const _ChartEmpty(
              icon: HugeIcons.strokeRoundedBarChart,
              message: 'No products produced in the last 30 days',
            )
          : BarChart(_data(isDark, color)),
    );
  }

  BarChartData _data(bool isDark, Color color) {
    final peak = products.fold<double>(
      0,
      (most, p) => math.max(most, p.quantity),
    );
    final axis = _valueAxis(peak);

    return BarChartData(
      maxY: axis.max,
      minY: 0,
      gridData: _grid(isDark, axis.step),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        topTitles: _hiddenTitles,
        rightTitles: _hiddenTitles,
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 36,
            interval: axis.step,
            getTitlesWidget: (value, meta) => _valueTitle(value, isDark),
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 38,
            getTitlesWidget: (value, meta) {
              final index = value.toInt();
              if (index < 0 || index >= products.length) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  shortName(products[index].name),
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: _axisStyle(
                    isDark,
                  ).copyWith(fontWeight: FontWeight.w500),
                ),
              );
            },
          ),
        ),
      ),
      barGroups: [
        for (var i = 0; i < products.length; i++)
          BarChartGroupData(
            x: i,
            barRods: [
              BarChartRodData(
                toY: products[i].quantity,
                color: color,
                width: 16,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(4),
                ),
              ),
            ],
          ),
      ],
      barTouchData: BarTouchData(
        touchTooltipData: BarTouchTooltipData(
          getTooltipColor: (group) =>
              isDark ? Colors.grey.shade800 : Colors.white,
          getTooltipItem: (group, groupIndex, rod, rodIndex) {
            final product = products[group.x];
            return BarTooltipItem(
              '${product.name}\n',
              TextStyle(
                color: isDark ? Colors.white : Colors.black,
                fontWeight: FontWeight.bold,
              ),
              children: [
                TextSpan(
                  text: formatQuantity(
                    double.parse(product.quantity.toStringAsFixed(2)),
                  ),
                  style: TextStyle(
                    color: color,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                TextSpan(
                  text: '\n${_orders(product.orders)}',
                  style: TextStyle(
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                    fontSize: 12,
                    fontWeight: FontWeight.normal,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
