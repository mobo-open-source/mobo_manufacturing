import 'package:flutter/material.dart';

import 'mobo_theme.dart';

/// Text styles of a list card, as mobo CRM's lead list.
class MoboListText {
  MoboListText._();

  /// The record's name: 15, w600, Mobo in both themes.
  static const TextStyle title = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: MoboTheme.primaryColor,
  );

  /// Supporting lines and footer labels: 13, black54 / white60.
  static TextStyle meta(bool isDark) =>
      TextStyle(fontSize: 13, color: isDark ? Colors.white60 : Colors.black54);

  /// The footer's value (a date, a total): the meta style in bold, or in
  /// [color] when the value itself carries a meaning (late, due today).
  static TextStyle metaStrong(bool isDark, {Color? color}) => TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.bold,
    color: color ?? (isDark ? Colors.white60 : Colors.black54),
  );
}

/// One record in a list view, as mobo CRM's lead card: white (grey[850] in
/// dark mode), radius 12, a 0.5px hairline, the soft card shadow, 14 inside
/// and 12 below.
class MoboListCard extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry margin;

  const MoboListCard({
    super.key,
    required this.child,
    this.onTap,
    this.margin = const EdgeInsets.only(bottom: 12),
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      margin: margin,
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[850] : Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: isDark ? Colors.grey[850]! : Colors.grey[200]!,
          width: 0.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D000000),
            offset: Offset(0, 6),
            blurRadius: 16,
            spreadRadius: 2,
          ),
        ],
      ),
      // The ripple draws inside the rounded card, not over its margin.
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Padding(padding: const EdgeInsets.all(14), child: child),
        ),
      ),
    );
  }
}

/// The first row of a [MoboListCard]: the name, then the status badge(s)
/// and the row's ⋮ menu at the right end.
class MoboListCardHeader extends StatelessWidget {
  final String title;

  /// Status badges, drawn in order with a 6px gap.
  final List<Widget> badges;

  /// The row-action menu (or a loader standing in for it), in a 32px box.
  final Widget? menu;
  final int maxLines;

  const MoboListCardHeader({
    super.key,
    required this.title,
    this.badges = const [],
    this.menu,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: MoboListText.title,
          ),
        ),
        for (var i = 0; i < badges.length; i++) ...[
          SizedBox(width: i == 0 ? 8 : 6),
          badges[i],
        ],
        if (menu != null) ...[
          const SizedBox(width: 4),
          SizedBox(width: 32, height: 32, child: Center(child: menu)),
        ],
      ],
    );
  }
}

/// A supporting line of a [MoboListCard] (contact, product, quantities).
class MoboListCardLine extends StatelessWidget {
  final String text;
  final double top;

  const MoboListCardLine(this.text, {super.key, this.top = 4});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: MoboListText.meta(isDark),
      ),
    );
  }
}

/// The last row of a [MoboListCard], as CRM's "Created Date … 2026-09-14":
/// a label at the left and its value, bold, at the right.
class MoboListCardFooter extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const MoboListCardFooter({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Text(label, style: MoboListText.meta(isDark)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MoboListText.metaStrong(isDark, color: valueColor),
            ),
          ),
        ],
      ),
    );
  }
}
