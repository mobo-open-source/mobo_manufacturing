import 'package:flutter/material.dart';

import '../../shared/widgets/mobo/mobo_list_card.dart';
import '../../shared/widgets/mobo/mobo_theme.dart';
import '../model/bom_models.dart';

/// The colour a bill of materials type is shown in.
Color bomTypeColor(String type) {
  switch (type) {
    case 'normal':
      return StatusColors.blue;
    case 'phantom':
      return StatusColors.orange;
    default:
      return StatusColors.teal;
  }
}

/// A small rounded label: a BoM type, or *Archived* — the app's status badge.
class BomChip extends StatelessWidget {
  final String label;
  final Color color;

  const BomChip({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) =>
      StatusColors.buildStatusBadge(label, color);
}

/// A tappable card for one bill of materials in the list.
class BomCard extends StatelessWidget {
  final BomItem bom;
  final VoidCallback onTap;

  /// Shows the company, which only means something to a multi-company user.
  final bool showCompany;

  /// Space around the card: 12 below it in a plain list.
  final EdgeInsetsGeometry margin;

  const BomCard({
    super.key,
    required this.bom,
    required this.onTap,
    this.showCompany = false,
    this.margin = const EdgeInsets.only(bottom: 12),
  });

  @override
  Widget build(BuildContext context) {
    final counts = <String>[
      '${bom.componentCount} component${bom.componentCount == 1 ? '' : 's'}',
      if (bom.operationCount > 0)
        '${bom.operationCount} operation${bom.operationCount == 1 ? '' : 's'}',
      if (bom.byproductCount > 0)
        '${bom.byproductCount} by-product${bom.byproductCount == 1 ? '' : 's'}',
    ];

    final quantity = [
      formatQuantity(bom.quantity),
      if (bom.uomName.isNotEmpty) bom.uomName,
    ].join(' ');

    return Opacity(
      // An archived record is still readable, but plainly not the live one.
      opacity: bom.active ? 1 : 0.7,
      child: MoboListCard(
        margin: margin,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MoboListCardHeader(
              title: bom.title,
              maxLines: 2,
              badges: [
                if (!bom.active)
                  const BomChip(label: 'Archived', color: StatusColors.red),
                BomChip(
                  label: bomTypeLabel(bom.type),
                  color: bomTypeColor(bom.type),
                ),
              ],
            ),
            if (bom.code.isNotEmpty)
              MoboListCardLine('Reference: ${bom.code}', top: 8),
            if (bom.variantName.isNotEmpty)
              MoboListCardLine('Variant: ${bom.variantName}'),
            MoboListCardLine('Quantity: $quantity'),
            MoboListCardLine(counts.join(' · ')),
            if (showCompany && bom.companyName.isNotEmpty)
              MoboListCardLine(bom.companyName),
          ],
        ),
      ),
    );
  }
}
