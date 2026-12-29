import 'package:flutter/material.dart';

import '../../BoM/widgets/bom_card.dart' show BomChip;
import '../../shared/widgets/mobo/mobo_list_card.dart';
import '../../shared/widgets/mobo/mobo_theme.dart';
import '../model/work_center_models.dart';

/// A tag of a work center: the same pill for every tag, whatever colour Odoo
/// gives it — the look of a selected value in the form's pickers (pale brand
/// tint, thin brand border, fully rounded), without the close icon.
class WorkCenterTagChip extends StatelessWidget {
  final WorkCenterTag tag;

  const WorkCenterTagChip(this.tag, {super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const primary = MoboTheme.primaryColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? primary.withValues(alpha: 0.25) : MoboTheme.primaryTint,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: primary.withValues(alpha: isDark ? 0.6 : 0.35),
        ),
      ),
      child: Text(
        tag.name,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: primary,
        ),
      ),
    );
  }
}

/// A tappable card for one work center in the list.
class WorkCenterCard extends StatelessWidget {
  final WorkCenterItem center;
  final VoidCallback onTap;

  /// Shows the company, which only means something to a multi-company user.
  final bool showCompany;

  /// Space around the card: 12 below it in a plain list.
  final EdgeInsetsGeometry margin;

  const WorkCenterCard({
    super.key,
    required this.center,
    required this.onTap,
    this.showCompany = false,
    this.margin = const EdgeInsets.only(bottom: 12),
  });

  @override
  Widget build(BuildContext context) {
    final work = <String>[
      if (center.ready > 0) '${center.ready} to launch',
      if (center.inProgress > 0) '${center.inProgress} in progress',
      if (center.late > 0) '${center.late} late',
    ];

    return Opacity(
      // An archived record is still readable, but plainly not the live one.
      opacity: center.active ? 1 : 0.7,
      child: MoboListCard(
        margin: margin,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MoboListCardHeader(
              title: center.name,
              maxLines: 2,
              badges: [
                if (!center.active)
                  const BomChip(label: 'Archived', color: StatusColors.red),
              ],
            ),
            if (center.code.isNotEmpty)
              MoboListCardLine('Code: ${center.code}', top: 8),
            _ColoredLine(
              text: work.isEmpty
                  ? (center.total == 0
                        ? 'No work orders'
                        : '${center.total} work order'
                              '${center.total == 1 ? '' : 's'}')
                  : work.join(' · '),
              color: center.late > 0 ? StatusColors.red : null,
            ),
            if (showCompany && center.companyName.isNotEmpty)
              MoboListCardLine(center.companyName),
            if (center.oee > 0)
              _ColoredLine(
                text: 'OEE ${center.oee.round()}%',
                color: center.belowTarget
                    ? StatusColors.red
                    : StatusColors.green,
              ),
          ],
        ),
      ),
    );
  }
}

/// A [MoboListCardLine] that takes [color] when its fact is a warning.
class _ColoredLine extends StatelessWidget {
  final String text;
  final Color? color;

  const _ColoredLine({required this.text, this.color});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: MoboListText.meta(isDark).copyWith(color: color),
      ),
    );
  }
}
