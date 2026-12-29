import 'package:flutter/material.dart';
import '../../../../../core/colors/app_colors.dart';
import '../../service/picker_search.dart';
import '../../../../../shared/widgets/edit_dropdown_field.dart';
import '../../../../../shared/widgets/field_label.dart';
import '../../../../../shared/widgets/mobo/mobo_theme.dart';

import '../../models/bom.dart';
import '../../models/product.dart';
import '../../models/user_model.dart';
import '../../../../services/mo_display.dart';

/// Reusable row widget for displaying and editing a single detail field in the Manufacturing Order form.
///
/// Supports:
/// • Read-only display mode
/// • Editable mode with appropriate input (dropdown for Product/BOM/Responsible, number field for Quantity, date picker for dates)
/// • Conditional rendering based on `label` (Product, Bill of Material, Quantity, Responsible, Scheduled Date, End Date, etc.)
/// • Dark/light theme awareness
/// • Callbacks for value changes and edit tap events
class DetailRowWidget extends StatelessWidget {
  final String label;
  final String value;
  final bool isEditable;
  final Color? valueColor;
  final bool isEditing;
  final List<Bom> billOfMaterial;
  final List<Product> products;
  final List<UserModel> users;
  final Map<String, dynamic> moItem;

  /// Marks the label with a required-field `*` in edit mode.
  final bool isRequired;

  /// Validation message shown under the input while editing. Null when valid.
  final String? errorText;

  // Callbacks for value changes (only called in edit mode)
  final ValueChanged<Map<String, dynamic>?>? onProductChanged;
  final ValueChanged<Map<String, dynamic>?>? onBomChanged;
  final ValueChanged<Map<String, dynamic>?>? onUserChanged;
  final ValueChanged<String>? onQtyChanged;
  final ValueChanged<DateTime>? onScheduleDateChanged;
  final ValueChanged<DateTime>? onEndDateChanged;

  /// When set, the date field shows a clear (x) button while it holds a date.
  /// Left null on screens where the date can't be emptied.
  final VoidCallback? onScheduleDateCleared;
  final VoidCallback? onEndDateCleared;

  /// The date currently held by a date row. Seeds the picker so it opens on
  /// the existing pick; [value] is only a display string and its format varies
  /// per screen, so it can't be reliably parsed back.
  final DateTime? selectedDate;

  /// The first and last day a date row's picker offers. Left null, it offers
  /// 2000 to 2100. They keep the end date later than the scheduled date.
  final DateTime? firstDate;
  final DateTime? lastDate;

  /// Called when user taps the edit icon (if present in parent)
  final VoidCallback? onEditTapped;

  const DetailRowWidget({
    super.key,
    required this.label,
    required this.value,
    required this.isEditable,
    required this.isEditing,
    required this.billOfMaterial,
    required this.products,
    required this.users,
    required this.moItem,
    this.isRequired = false,
    this.errorText,
    this.valueColor,
    this.onProductChanged,
    this.onBomChanged,
    this.onUserChanged,
    this.onQtyChanged,
    this.onScheduleDateChanged,
    this.onEndDateChanged,
    this.onScheduleDateCleared,
    this.onEndDateCleared,
    this.selectedDate,
    this.firstDate,
    this.lastDate,
    this.onEditTapped,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: isEditing
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FieldLabel(
                  text: label,
                  isRequired: isRequired,
                  style: TextStyle(
                    fontWeight: FontWeight.w400,
                    color: isDark ? Colors.white70 : const Color(0xff7F7F7F),
                  ),
                ),
                const SizedBox(height: 10),
                _buildEditableWidget(context),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w400,
                    color: isDark ? Colors.white70 : const Color(0xff7F7F7F),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    value,
                    style: TextStyle(
                      color: isDark ? Colors.white : Colors.black,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                    textAlign: TextAlign.end,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
    );
  }

  /// Builds the appropriate editable input widget based on the field `label`.
  Widget _buildEditableWidget(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    switch (label) {
      case 'Product':
        final selectedProductMap = moItem['product_id'] is List
            ? {
                'id': moItem['product_id'][0] ?? 0,
                'name': moItem['product_id'][1]?.toString() ?? '-',
              }
            : null;

        return EditDropdownField(
          key: ValueKey('product_${selectedProductMap?['id'] ?? 'null'}'),
          fieldName: 'Product',
          idNotNameShow: true,
          isFieldEdit: true,
          items: products.map((p) => p.toJson()).toList(),
          onSearch: PickerSearches.products(products),
          value: selectedProductMap,
          errorText: errorText,
          onChanged: (value) => onProductChanged?.call(value),
        );

      case 'Bill of Material':
        final selectedBomMap = moItem['bom_id'] is List
            ? {
                'id': moItem['bom_id'][0] ?? 0,
                'name': moItem['bom_id'][1]?.toString() ?? '-',
              }
            : null;

        return EditDropdownField(
          key: ValueKey('bom_${selectedBomMap?['id'] ?? 'null'}'),
          fieldName: 'BOM',
          idNotNameShow: true,
          isFieldEdit: true,
          items: billOfMaterial.map((p) => p.toJson()).toList(),
          onSearch: PickerSearches.boms(billOfMaterial),
          value: selectedBomMap,
          onChanged: (value) => onBomChanged?.call(value),
        );

      case 'Quantity':
        final bool showProduce = moItem['show_produce'] == true;

        final quantityField = TextFormField(
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          initialValue: showProduce
              ? moItem['qty_produced']?.toString() ?? '0'
              : moItem['product_qty']?.toString() ?? '0',
          onChanged: (val) => onQtyChanged?.call(val),
          cursorColor: MoboTheme.primaryColor,
          style: MoboTheme.fieldValueStyle(isDark),
          decoration: _withError(
            MoboTheme.fieldDecoration(isDark, hintText: 'Qty'),
            hasError: errorText != null,
          ),
        );

        // The message goes under the whole row rather than in the field's own
        // decoration — a narrowed 100px input (only needed to share the row
        // with the "To Produce" label below) would clip it. When there's no
        // label to share space with, the field fills the row like every
        // other field on this form instead of sitting in a cramped fixed box.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                showProduce
                    ? SizedBox(width: 100, child: quantityField)
                    : Expanded(child: quantityField),

                if (showProduce) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '/ ${moQuantityText(moItem['product_qty'], moItem)} To Produce',
                      style: TextStyle(
                        color: isDark ? Colors.white70 : Colors.black54,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (errorText != null) ...[
              const SizedBox(height: 6),
              Text(
                errorText!,
                style: const TextStyle(color: AppColors.error, fontSize: 12),
              ),
            ],
          ],
        );

      case 'Responsible':
        final selectedUserMap = moItem['user_id'] is List
            ? {
                'id': moItem['user_id'][0] ?? 0,
                'name': moItem['user_id'][1]?.toString() ?? '-',
              }
            : null;

        return EditDropdownField(
          fieldName: 'Responsible',
          idNotNameShow: true,
          isFieldEdit: true,
          items: users.map((u) => u.toJson()).toList(),
          onSearch: PickerSearches.users(users),
          value: selectedUserMap,
          onChanged: (value) => onUserChanged?.call(value),
        );

      case 'Scheduled Date':
        return _buildDatePicker(
          context,
          onScheduleDateChanged,
          onScheduleDateCleared,
        );

      case 'End Date':
        return _buildDatePicker(context, onEndDateChanged, onEndDateCleared);

      default:
        return TextField(
          controller: TextEditingController(text: value),
          onSubmitted: (_) => onEditTapped?.call(),
        );
    }
  }

  /// Builds a tappable date input field that shows a date picker on tap, with
  /// a clear (x) button when [onCleared] is supplied and a date is set.
  Widget _buildDatePicker(
    BuildContext context,
    ValueChanged<DateTime>? onDateChanged,
    VoidCallback? onCleared,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canClear = onCleared != null && value.isNotEmpty;
    return GestureDetector(
      onTap: () async {
        final first = firstDate ?? DateTime(2000);
        final last = lastDate ?? DateTime(2100);
        var initialDate =
            selectedDate ?? DateTime.tryParse(value) ?? DateTime.now();
        // The picker refuses an opening day outside its range.
        if (initialDate.isBefore(first)) initialDate = first;
        if (initialDate.isAfter(last)) initialDate = last;
        final pickedDate = await showDatePicker(
          context: context,
          initialDate: initialDate,
          firstDate: first,
          lastDate: last,
        );
        if (pickedDate != null) onDateChanged?.call(pickedDate);
      },
      child: InputDecorator(
        decoration: MoboTheme.fieldDecoration(isDark, hintText: 'Select Date'),
        child: Row(
          children: [
            Expanded(
              child: Text(
                value.isEmpty ? "Select Date" : value,
                style: TextStyle(
                  fontWeight: FontWeight.w500,
                  color: value.isEmpty
                      ? (isDark ? Colors.white60 : Colors.black54)
                      : (isDark ? Colors.white : Colors.black),
                ),
              ),
            ),
            if (canClear)
              // Its own tap target, so clearing doesn't also open the picker.
              InkResponse(
                onTap: onCleared,
                radius: 16,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.close,
                    size: 18,
                    color: isDark ? Colors.white54 : Colors.grey[600],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// [decoration] with its resting and focus outlines in the error colour while
/// [hasError] — the message itself goes under the row, not in the field.
InputDecoration _withError(
  InputDecoration decoration, {
  required bool hasError,
}) {
  if (!hasError) return decoration;
  OutlineInputBorder red(double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(AppRadius.md),
    borderSide: BorderSide(color: AppColors.error, width: width),
  );
  return decoration.copyWith(enabledBorder: red(1.5), focusedBorder: red(2));
}
