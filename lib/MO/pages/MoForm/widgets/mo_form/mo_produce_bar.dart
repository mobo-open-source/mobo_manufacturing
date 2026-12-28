import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../../core/colors/app_colors.dart';
import '../../../../services/mo_display.dart';
import '../../../../../shared/widgets/mobo/mobo_theme.dart';
import '../../../../../shared/widgets/mobo/mobo_loader.dart';

/// The bottom bar of an order that can be produced, with what the header of
/// Odoo's form has:
/// • the quantity being produced, `4.00 / 10.00 Units` — tap to change it
/// • *Produce All*, or *Produce* once a part is set
///
/// Producing a part makes Odoo ask whether to create a backorder for the rest;
/// *Create backorder* finishes this order with what was produced and opens a
/// new one (`…-002`) for the remainder.
///
/// The quantity is not offered for a product tracked by serial number: each
/// serial is one unit, set through the Lot/Serial Number field.
class MoProduceBar extends StatelessWidget {
  final Map<dynamic, dynamic> order;
  final bool busy;
  final VoidCallback onEditQuantity;
  final VoidCallback onProduce;

  const MoProduceBar({
    super.key,
    required this.order,
    required this.onEditQuantity,
    required this.onProduce,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canSetQuantity = order['product_tracking'] != 'serial';
    final label = moProduceLabel(order);

    final quantity = Material(
      color: isDark ? Colors.grey[850] : const Color(0xFFF2F4F6),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: busy || !canSetQuantity ? null : onEditQuantity,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Quantity',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.grey[400] : Colors.grey[600],
                      ),
                    ),
                    Text(
                      moProducingText(order),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
              if (canSetQuantity)
                Icon(
                  HugeIcons.strokeRoundedPencilEdit02,
                  size: 18,
                  color: AppColors.primary,
                ),
            ],
          ),
        ),
      ),
    );

    final produce = ElevatedButton(
      onPressed: busy ? null : onProduce,
      // MoboButton's: the full 48px of the bar (not the 40px an
      // ElevatedButton draws inside its tap target), radius 12, flat.
      style: ElevatedButton.styleFrom(
        elevation: 0,
        shadowColor: Colors.transparent,
        minimumSize: const Size(0, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        // Only ever disabled while something runs: brand, with the wave.
        disabledBackgroundColor: disabledButtonColors(
          isDark,
          busy: busy,
        ).background,
        disabledForegroundColor: MoboTheme.disabledButtonText,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
      child: busy
          ? ButtonLoading(label: label, fontSize: 16, loaderSize: 24)
          : Text(
              label,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
    );

    return Container(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        12 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? Colors.grey[800]! : Colors.grey[200]!,
          ),
        ),
      ),
      child: SizedBox(
        height: 48,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: quantity),
            const SizedBox(width: 12),
            Expanded(child: produce),
          ],
        ),
      ),
    );
  }
}
