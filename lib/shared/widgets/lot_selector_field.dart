import 'package:flutter/material.dart';

import '../services/lot_service.dart';
import 'edit_dropdown_field.dart';

/// Searchable Lot/Serial picker, shared by every screen that scraps a tracked
/// product.
///
/// Mirrors the Odoo `lot_id` widget on `stock.scrap`:
/// • only rendered when the product is tracked (caller decides via [tracking])
/// • restricted to the lots of the selected product (caller loads them)
/// • labelled "Serial Number" for serial tracking, "Lot/Serial Number" otherwise
/// • required — the view marks it `required="tracking != 'none'"`
///
/// Visually it is an [EditDropdownField] like every other dropdown in the app,
/// with each option carrying its on-hand quantity so the operator can tell at a
/// glance which lots are actually in stock.
class LotSelectorField extends StatelessWidget {
  /// `product.product.tracking` of the product being scrapped.
  final String tracking;

  /// Lots available for the selected product.
  final List<LotOption> lots;

  /// Currently selected lot, if any.
  final LotOption? selectedLot;

  /// True while [lots] are being fetched for a freshly picked product.
  final bool isLoading;

  /// False renders the field read-only (e.g. a validated scrap).
  final bool enabled;

  /// Validation message shown under the field.
  final String? errorText;

  final ValueChanged<LotOption?> onChanged;

  /// Set when the caller renders its own label above the field.
  final bool hideLabel;

  const LotSelectorField({
    super.key,
    required this.tracking,
    required this.lots,
    required this.onChanged,
    this.selectedLot,
    this.isLoading = false,
    this.enabled = true,
    this.errorText,
    this.hideLabel = false,
  });

  @override
  Widget build(BuildContext context) {
    return EditDropdownField(
      fieldName: LotService.fieldLabel(tracking),
      icon: Icons.qr_code_2,
      isRequired: true,
      idNotNameShow: hideLabel,
      isFieldEdit: enabled,
      isLoading: isLoading,
      errorText: errorText,
      items: lots.map(_asItem).toList(),
      value: selectedLot == null ? null : _asItem(selectedLot!),
      onChanged: (item) {
        if (item == null || item.isEmpty) {
          onChanged(null);
          return;
        }
        onChanged(
          LotOption(
            id: item['id'] as int,
            name: (item['name'] ?? '').toString(),
            onHand: (item['product_qty'] as num?)?.toDouble() ?? 0,
          ),
        );
      },
      itemSubtitleBuilder: (item, isDark) {
        final onHand = (item['product_qty'] as num?)?.toDouble() ?? 0;
        return Text(
          'On hand: ${_formatQty(onHand)}',
          style: TextStyle(
            fontSize: 12,
            color: onHand > 0
                ? (isDark ? Colors.green[300] : Colors.green[700])
                : (isDark ? Colors.orange[300] : Colors.orange[800]),
          ),
        );
      },
    );
  }

  /// `EditDropdownField` works on plain maps, so lots are adapted to that shape.
  static Map<String, dynamic> _asItem(LotOption lot) => {
    'id': lot.id,
    'name': lot.name,
    'product_qty': lot.onHand,
  };

  /// Drops the trailing `.0` so whole quantities read naturally.
  static String _formatQty(double qty) {
    if (qty == qty.roundToDouble()) return qty.toStringAsFixed(0);
    return qty.toStringAsFixed(2);
  }
}
