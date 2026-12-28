import 'package:flutter/material.dart';

import '../../../../../shared/widgets/mobo/mobo_theme.dart';

/// Shared "clean" card chrome for MO sub-pages (Overview, Unbuild,
/// Product Move, Traceability) — mirrors the card look used for the
/// Manufacturing Details section in [MOFormViewPage]: rounded corners,
/// soft shadow, grey850/white fill, and a titled header row with divider.
class MoTableCard extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;

  const MoTableCard({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[850] : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.18)
                : Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 18,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
          ),
          // Outside the content padding so the rule runs edge to edge.
          Divider(
            height: 1,
            color: isDark ? Colors.grey[700] : Colors.grey[200],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: child,
          ),
        ],
      ),
    );
  }
}

/// Soft-tint status pill shared by every MO status chip — mirrors
/// `_buildStatusCapsule` in [MOFormViewPage] so a "Done"/"Draft"/etc. badge
/// looks identical whether it's on the detail view, Overview, Unbuild,
/// Product Move, or Traceability tables.
/// The status badge of the order's tables: the app-wide one (CRM's), which
/// looks the same in both themes — [isDark] is kept for existing callers.
Widget buildStatusPill(String label, Color color, bool isDark) =>
    StatusColors.buildStatusBadge(label, color);

Widget buildCleanDataTable({
  required bool isDark,
  required List<DataColumn> columns,
  required List<DataRow> rows,
  double columnSpacing = 24,
  double horizontalMargin = 16,
}) {
  return LayoutBuilder(
    builder: (context, constraints) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          // Never narrower than the card it sits in, so a table with few
          // columns still spans the full width and its tinted header doesn't
          // float in a short block. Tables already wider than the viewport are
          // unaffected and keep scrolling horizontally.
          constraints: BoxConstraints(
            minWidth: constraints.maxWidth.isFinite ? constraints.maxWidth : 0,
          ),
          child: _cleanDataTable(
            isDark: isDark,
            columns: columns,
            rows: rows,
            columnSpacing: columnSpacing,
            horizontalMargin: horizontalMargin,
          ),
        ),
      );
    },
  );
}

/// The single colour every MO table's grid is drawn in — outline, row rules
/// and column separators alike.
Color tableGridColor(bool isDark) =>
    isDark ? Colors.grey[700]! : Colors.grey[300]!;

/// Rounded, outlined frame shared by every MO table.
///
/// Split out of [buildCleanDataTable] for the one table that cannot use it:
/// the Overview "Components & Operations" grid, which needs a raw [Table]
/// because its section headers are interleaved with the data rows. Sharing the
/// frame keeps its border identical to the rest rather than a hand-copied
/// approximation that drifts.
Widget tableGridFrame({required bool isDark, required Widget child}) {
  final radius = BorderRadius.circular(_tableGridRadius);
  return Container(
    // The content is clipped to the same curve as the outline, and the outline
    // is painted on top of it, so a tinted header row fills right into the
    // rounded corners: no sliver of card shows between fill and line, and the
    // fill can't cover the line either.
    foregroundDecoration: BoxDecoration(
      borderRadius: radius,
      border: Border.all(color: tableGridColor(isDark), width: 1),
    ),
    child: ClipRRect(borderRadius: radius, child: child),
  );
}

/// Corner radius of [tableGridFrame]'s outline and of the content clip inside
/// it; one value so the two can't drift apart.
const double _tableGridRadius = 5;

/// Row rules and column separators, matched to [tableGridFrame]'s outline.
TableBorder tableGridInsideBorder(bool isDark) {
  final gridColor = tableGridColor(isDark);
  return TableBorder(
    horizontalInside: BorderSide(color: gridColor, width: 0.6),
    verticalInside: BorderSide(color: gridColor, width: 0.6),
  );
}

Widget _cleanDataTable({
  required bool isDark,
  required List<DataColumn> columns,
  required List<DataRow> rows,
  required double columnSpacing,
  required double horizontalMargin,
}) {
  return tableGridFrame(
    isDark: isDark,
    child: DataTable(
      headingRowColor: WidgetStateProperty.all(
        isDark ? Colors.grey[800] : Colors.grey.shade50,
      ),
      dataRowColor: WidgetStateProperty.all(Colors.transparent),
      headingTextStyle: TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 13,
        color: isDark ? Colors.white : Colors.black87,
      ),
      dataTextStyle: TextStyle(
        fontSize: 13,
        color: isDark ? Colors.white70 : Colors.black87,
      ),
      // TableBorder draws both the row rules and the column separators, so
      // the built-in row divider is switched off to avoid doubling up.
      dividerThickness: 0,
      border: tableGridInsideBorder(isDark),
      horizontalMargin: horizontalMargin,
      columnSpacing: columnSpacing,
      columns: columns,
      rows: rows,
    ),
  );
}
