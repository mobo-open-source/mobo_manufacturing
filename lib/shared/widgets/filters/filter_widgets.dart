import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../mobo/mobo_theme.dart';

// The pieces of the "Filter & Group By" sheet and the list toolbar, as mobo
// Event draws them, so both apps' filters read as one design.

/// A selectable filter option: a rounded square (radius 8), no checkmark.
/// Picked, it is solid brand colour with white w600 text. At rest it is a
/// pale brand box with a grey outline in light mode and a neutral grey box in
/// dark mode. Every fill is opaque, so nothing glows on the dark sheet.
class FilterOptionChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Shown before the label (a date filter's calendar).
  final IconData? icon;

  const FilterOptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color fill;
    final Color outline;
    final Color text;
    if (selected) {
      fill = MoboTheme.primaryColor;
      outline = MoboTheme.primaryColor;
      text = Colors.white;
    } else if (isDark) {
      fill = MoboTheme.darkOptionFill;
      outline = MoboTheme.darkOptionBorder;
      text = Colors.white;
    } else {
      fill = MoboTheme.primaryTintSolid;
      outline = Colors.grey[300]!;
      text = Colors.black87;
    }

    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          // 1px less than the 8×12 inset, to make room for the outline.
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 11),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(color: outline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                HugeIcon(icon: icon!, size: 15, color: text),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    color: text,
                    fontSize: 13,
                    fontWeight: selected || isDark
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The filters currently applied, as removable capsules with a trailing ×.
/// Light: a pale brand box, brand @ 30% outline, brand text. Dark: a deep brand
/// box with the brand text lightened to stay readable on it.
class ActivatedFilterList extends StatelessWidget {
  final List<String> activeList;
  final ValueChanged<String>? onRemove;

  const ActivatedFilterList({
    super.key,
    required this.activeList,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fill = isDark ? MoboTheme.darkActiveFill : MoboTheme.primaryTintSolid;
    final outline = isDark
        ? MoboTheme.darkActiveBorder
        : MoboTheme.primaryColor.withValues(alpha: 0.3);
    final text = isDark ? MoboTheme.darkActiveText : MoboTheme.primaryColor;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final single in activeList)
          Semantics(
            button: true,
            label: 'Remove $single',
            child: GestureDetector(
              onTap: onRemove == null ? null : () => onRemove!(single),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(color: outline),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        single,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedMultiplicationSign,
                      color: text,
                      size: 14,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A heading inside a filter tab ("Status", "Components"): 14px w600 grey,
/// [top] above and 12 below. Pass [color] for the brand-coloured "Active
/// Filters" heading.
class FilterSectionTitle extends StatelessWidget {
  /// The side inset of the filter sheet; nothing inside adds its own.
  static const double inset = 16;

  final String text;
  final Color? color;

  /// Space above the heading; the first one in a tab sits closer to the tabs.
  final double top;

  const FilterSectionTitle(this.text, {super.key, this.color, this.top = 24});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 12),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: color ?? MoboTheme.secondaryLabelColor(isDark),
        ),
      ),
    );
  }
}

/// A group-by choice: a radio, a title and a line saying what it does. The
/// whole row is the target, not just the 20px radio.
class GroupByOptionRow extends StatelessWidget {
  final String title;
  final String? description;
  final bool selected;
  final VoidCallback onTap;

  /// Smaller and indented: a sub-choice (the date unit of a date grouping).
  final bool compact;

  const GroupByOptionRow({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.description,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasDescription = description != null && description!.isNotEmpty;

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.only(
            top: compact ? 10 : 16,
            bottom: compact ? 10 : 16,
            left: compact ? 36 : 0,
          ),
          child: Row(
            children: [
              FilterRadioMark(selected: selected),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: compact ? 14 : 16,
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    if (hasDescription) ...[
                      const SizedBox(height: 3),
                      Text(
                        description!,
                        style: TextStyle(
                          fontSize: 12,
                          color: MoboTheme.secondaryLabelColor(isDark),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The radio mark, drawn rather than Material's [Radio] (which brings its own
/// padding and splash): a grey ring until picked, then brand-coloured with a
/// centre dot.
class FilterRadioMark extends StatelessWidget {
  final bool selected;

  const FilterRadioMark({super.key, required this.selected});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeInOut,
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected
              ? MoboTheme.primaryColor
              : MoboTheme.secondaryLabelColor(isDark),
          width: selected ? 2 : 1.5,
        ),
      ),
      child: AnimatedScale(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeInOut,
        scale: selected ? 1 : 0,
        child: Container(
          width: 10,
          height: 10,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: MoboTheme.primaryColor,
          ),
        ),
      ),
    );
  }
}

/// Height of the toolbar's query pills ("N Active", the Group By pill).
/// mobo Event's 36px, the height of the toolbar's controls, whether one or
/// both show.
const double _queryPillHeight = 36;

/// The toolbar pill of a list whose filters are on: "2 Active". Black (white
/// in dark mode), fully rounded.
class ActiveFiltersPill extends StatelessWidget {
  final int count;

  const ActiveFiltersPill({super.key, required this.count});

  /// The room the pill for [count] filters takes, at [style].
  static double widthFor(int count, TextStyle style, TextScaler scaler) =>
      _textWidth('$count Active', style, scaler) + 24;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: _queryPillHeight,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      // No `alignment:` on the Container: it would then grow to the whole
      // width it is offered. Centred by its own box instead.
      decoration: BoxDecoration(
        color: isDark ? Colors.white : Colors.black,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          '$count Active',
          maxLines: 1,
          style: queryPillTextStyle.copyWith(
            color: isDark ? Colors.black : Colors.white,
          ),
        ),
      ),
    );
  }
}

/// The toolbar pill of a grouped list: the "N Active" pill's twin, with a
/// layers icon in front to say it is a grouping rather than a count.
///
/// [iconOnly] keeps just the icon, for a toolbar with no room for the name;
/// the name is then its tooltip and what screen readers say.
class GroupByPill extends StatelessWidget {
  final String label;
  final bool iconOnly;

  const GroupByPill({super.key, required this.label, this.iconOnly = false});

  /// The room [label] needs beside its icon, at [style].
  static double widthFor(String label, TextStyle style, TextScaler scaler) =>
      _textWidth(label, style, scaler) + _padding * 2 + _iconSize + _iconGap;

  static const double _padding = 12;
  static const double _iconSize = 16;
  static const double _iconGap = 6;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? Colors.black : Colors.white;

    // Icon-only it is a round badge, the pill's height.
    final pill = Container(
      height: _queryPillHeight,
      width: iconOnly ? _queryPillHeight : null,
      padding: EdgeInsets.symmetric(horizontal: iconOnly ? 0 : _padding),
      decoration: BoxDecoration(
        color: isDark ? Colors.white : Colors.black,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.layers_outlined, size: _iconSize, color: foreground),
          if (!iconOnly) ...[
            const SizedBox(width: _iconGap),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: queryPillTextStyle.copyWith(color: foreground),
              ),
            ),
          ],
        ],
      ),
    );
    if (!iconOnly) return pill;
    return Tooltip(
      message: 'Grouped by $label',
      child: Semantics(label: 'Grouped by $label', child: pill),
    );
  }
}

/// The text of the toolbar's query pills.
const TextStyle queryPillTextStyle = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w600,
);

double _textWidth(String text, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The "1-7 / 7" counter pill: 36px tall, fully rounded, bordered, no shadow.
class PaginationCounterPill extends StatelessWidget {
  final String text;
  final double height;

  const PaginationCounterPill({
    super.key,
    required this.text,
    this.height = 36,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[800] : Colors.grey[100],
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(
          color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: isDark ? Colors.white70 : Colors.black87,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
