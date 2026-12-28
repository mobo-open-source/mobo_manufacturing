import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../../../shared/widgets/edit_dropdown_field.dart';
import '../../../models/product.dart';
import 'mo_dialog_kit.dart';

/// Dialog for adding a new component/product line (stock move) to a Manufacturing Order.
///
/// Features:
/// • Dropdown to select a product from the provided list
/// • Input field for "To Consume" quantity (always shown)
/// • Optional "Produced Quantity" field (shown only when MO is **not** in draft state)
/// • Validates product selection
/// • Keeps the Add button loading until `onAdd(productId, productName,
///   toConsume, quantity)` completes: closed when the line was added, left
///   open with what was entered, and the reason, when it was not
///
/// Laid out as mobo CRM's form dialogs ([MoFormDialog]): a close icon in the
/// title row instead of a Cancel button.
class AddProductLineDialog extends StatefulWidget {
  /// List of available products to choose from
  final List<Product> products;
  final bool isDraft;

  /// Adds the line: (productId, productName, toConsumeQty, producedQty).
  /// Completes with why it could not be added, or null when it was.
  final Future<String?> Function(int, String, double, double) onAdd;

  const AddProductLineDialog({
    super.key,
    required this.products,
    required this.isDraft,
    required this.onAdd,
  });

  @override
  State<AddProductLineDialog> createState() => _AddProductLineDialogState();
}

class _AddProductLineDialogState extends State<AddProductLineDialog> {
  final TextEditingController qtyToConsumeController = TextEditingController(
    text: '0',
  );
  final TextEditingController qtyController = TextEditingController(text: '0');
  int? selectedMo;
  String? selectedMoName;

  /// The line has been sent and Odoo has not answered yet.
  bool isLoading = false;

  /// Why the line was not added, shown under the fields.
  String? errorMessage;

  /// Whether the required fields are actually filled: a product picked, and
  /// a "To Consume" quantity greater than zero — the controller defaults to
  /// `'0'`, so a plain non-empty check would leave Add enabled even before
  /// the user touches the field.
  bool get _canAdd {
    if (selectedMo == null) return false;
    final toConsume = double.tryParse(qtyToConsumeController.text.trim());
    return toConsume != null && toConsume > 0;
  }

  @override
  void dispose() {
    qtyToConsumeController.dispose();
    qtyController.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    // Re-read here rather than trusting `_canAdd` from when the button was
    // built: a quick clear-then-tap can empty the fields in between.
    final productId = selectedMo;
    if (productId == null || isLoading || !_canAdd) return;

    final toConsume =
        double.tryParse(qtyToConsumeController.text.trim()) ?? 0.0;
    final quantity = double.tryParse(qtyController.text.trim()) ?? 0.0;
    final navigator = Navigator.of(context);
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    final error = await widget.onAdd(
      productId,
      selectedMoName ?? 'Unnamed',
      toConsume,
      quantity,
    );
    if (!mounted) return;
    if (error == null) {
      navigator.pop();
    } else {
      setState(() {
        isLoading = false;
        errorMessage = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MoFormDialog(
      title: 'Add Product Line',
      busy: isLoading,
      submit: MoboSubmitButton(
        label: 'Add',
        loadingLabel: 'Adding...',
        icon: HugeIcons.strokeRoundedPackageAdd,
        isLoading: isLoading,
        isReady: _canAdd,
        onPressed: _canAdd ? _add : null,
      ),
      child: AbsorbPointer(
        absorbing: isLoading,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const MoFormLabel('Product', isRequired: true),
            EditDropdownField(
              fieldName: 'Product',
              idNotNameShow: true,
              isFieldEdit: true,
              items: widget.products.map((p) => p.toJson()).toList(),
              value: selectedMo != null
                  ? widget.products
                        .firstWhere(
                          (element) => element.id == selectedMo,
                          orElse: () => Product(id: 0, name: ''),
                        )
                        .toJson()
                  : null,
              onChanged: (value) {
                setState(() {
                  selectedMo = value?['id'];
                  selectedMoName = value?['name'];
                });
              },
            ),
            const SizedBox(height: 16),

            const MoFormLabel('To Consume Qty', isRequired: true),
            TextField(
              controller: qtyToConsumeController,
              onChanged: (_) => setState(() {}),
              style: moFieldTextStyle(context),
              decoration: moFieldDecoration(context, hint: 'To Consume Qty'),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
            ),

            // The quantity consumed so far, once the order is under way.
            if (!widget.isDraft) ...[
              const SizedBox(height: 16),
              const MoFormLabel('Quantity'),
              TextField(
                controller: qtyController,
                style: moFieldTextStyle(context),
                decoration: moFieldDecoration(context, hint: 'Quantity'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
              ),
            ],
            if (errorMessage != null) ...[
              const SizedBox(height: 16),
              MoInlineMessage(text: errorMessage!),
            ],
          ],
        ),
      ),
    );
  }
}
