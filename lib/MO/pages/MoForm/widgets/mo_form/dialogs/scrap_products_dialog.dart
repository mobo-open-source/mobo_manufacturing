import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../../../shared/services/lot_service.dart';
import '../../../../../../shared/widgets/edit_dropdown_field.dart';
import '../../../../../../shared/widgets/lot_selector_field.dart';
import '../../../models/product.dart';
import 'mo_dialog_kit.dart';

/// Dialog for scrapping one or more components/materials from a Manufacturing Order.
///
/// Allows the user to:
/// • Select a product from the list of scrappable items
/// • Pick the Lot/Serial number when the product is tracked
/// • Enter the quantity to scrap (locked to 1 for serial-tracked products)
/// • Optionally check "Replenish Quantities" (triggers stock replenishment)
/// • Validates product / lot selection before confirming
/// • Calls `onScrap(productId, quantity, shouldReplenish, lotId)` on confirm,
///   and keeps the Scrap button loading until it completes: closed when it
///   went through, left open with what was entered when it did not
///
/// Laid out as mobo CRM's form dialogs ([MoFormDialog]): a close icon in the
/// title row instead of a Cancel button.
///
/// Lot handling follows `stock.scrap` in Odoo:
/// `lot_id` is shown only when `product_id.tracking != 'none'` and is then
/// required, and `scrap_qty` is read-only for serial tracking.
class ScrapProductsDialog extends StatefulWidget {
  final List<Product> productScrap;

  /// Completes with whether the scrap went through.
  final Future<bool> Function(
    int productId,
    double quantity,
    bool replenish,
    int? lotId,
  )
  onScrap;

  const ScrapProductsDialog({
    super.key,
    required this.productScrap,
    required this.onScrap,
  });

  @override
  State<ScrapProductsDialog> createState() => _ScrapProductsDialogState();
}

class _ScrapProductsDialogState extends State<ScrapProductsDialog> {
  Product? selectedProduct;
  double quantity = 1.0;
  bool replenishQty = false;
  String errorMessage = '';

  /// The scrap has been sent and Odoo has not answered yet.
  bool _isScrapping = false;

  /// Shown under the product field, like the lot field's own error.
  String? productError;

  /// Lot/serial state for the selected product.
  List<LotOption> lots = [];
  LotOption? selectedLot;
  bool isLoadingLots = false;
  String? lotError;

  /// Whether the current user may see lot/serial numbers at all
  /// (`stock.group_production_lot`).
  bool hasLotGroup = true;

  final TextEditingController quantityController = TextEditingController(
    text: '1',
  );

  bool get _isTracked => hasLotGroup && (selectedProduct?.isTracked ?? false);

  bool get _isSerial => _isTracked && selectedProduct!.isSerialTracked;

  bool get _canSubmit =>
      selectedProduct != null &&
      quantity > 0 &&
      (!_isTracked || selectedLot != null);

  @override
  void initState() {
    super.initState();
    _resolveLotGroup();
  }

  @override
  void dispose() {
    quantityController.dispose();
    super.dispose();
  }

  Future<void> _resolveLotGroup() async {
    final granted = await LotService.hasLotGroup();
    if (!mounted) return;
    setState(() => hasLotGroup = granted);
  }

  /// Reloads the candidate lots whenever a different product is selected.
  Future<void> _onProductChanged(Product? product) async {
    setState(() {
      selectedProduct = product;
      selectedLot = null;
      lots = [];
      lotError = null;
      productError = null;
      errorMessage = '';
      // Serial-tracked products are scrapped one unit at a time.
      if (product?.isSerialTracked ?? false) {
        quantity = 1.0;
        quantityController.text = '1';
      }
    });

    if (product == null || !product.isTracked || !hasLotGroup) return;

    setState(() => isLoadingLots = true);
    final loaded = await LotService.loadLots(product.id);
    if (!mounted) return;
    setState(() {
      lots = loaded;
      isLoadingLots = false;
    });
  }

  /// Validates the form the same way the Odoo view would, then scraps and
  /// waits for Odoo with the button loading.
  Future<void> _submit() async {
    if (_isScrapping) return;
    if (selectedProduct == null) {
      setState(() {
        productError = 'Please select a product.';
        errorMessage = '';
      });
      return;
    }
    if (_isTracked && selectedLot == null) {
      setState(() {
        lotError =
            'Please select a ${LotService.fieldLabel(selectedProduct!.tracking).toLowerCase()}.';
        errorMessage = '';
      });
      return;
    }
    if (quantity <= 0) {
      setState(() => errorMessage = 'You can only enter positive quantities.');
      return;
    }

    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _isScrapping = true;
      errorMessage = '';
    });
    final ok = await widget.onScrap(
      selectedProduct!.id,
      _isSerial ? 1.0 : quantity,
      replenishQty,
      selectedLot?.id,
    );
    if (!mounted) return;
    if (!ok) {
      setState(() => _isScrapping = false);
      return;
    }
    // Odoo may have asked to confirm a scrap beyond the stock on hand, in a
    // dialog now on top of this one: close this one, not that.
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return MoFormDialog(
      title: 'Scrap Products',
      busy: _isScrapping,
      submit: MoboSubmitButton(
        label: 'Scrap',
        loadingLabel: 'Scrapping...',
        icon: HugeIcons.strokeRoundedDelete02,
        isLoading: _isScrapping,
        isReady: _canSubmit,
        onPressed: _canSubmit ? _submit : null,
      ),
      child: AbsorbPointer(
        // The fields stay as they are while Odoo is answering.
        absorbing: _isScrapping,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const MoFormLabel('Product', isRequired: true),
            EditDropdownField(
              fieldName: 'Product',
              idNotNameShow: true,
              isFieldEdit: true,
              isRequired: true,
              items: widget.productScrap.map((p) => p.toJson()).toList(),
              value: selectedProduct?.toJson(),
              errorText: productError,
              onChanged: (item) => _onProductChanged(
                item == null ? null : Product.fromJson(item),
              ),
            ),
            const SizedBox(height: 16),

            // Lot / serial number, for tracked products only.
            if (_isTracked) ...[
              LotSelectorField(
                tracking: selectedProduct!.tracking,
                lots: lots,
                selectedLot: selectedLot,
                isLoading: isLoadingLots,
                errorText: lotError,
                onChanged: (lot) {
                  setState(() {
                    selectedLot = lot;
                    lotError = null;
                  });
                },
              ),
              const SizedBox(height: 16),
            ],

            const MoFormLabel('Quantity', isRequired: true),
            TextFormField(
              controller: quantityController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              // Odoo makes scrap_qty read-only for serial tracking.
              readOnly: _isSerial,
              style: moFieldTextStyle(context),
              decoration: moFieldDecoration(context, hint: 'Enter Quantity'),
              onChanged: (value) {
                setState(() {
                  quantity = double.tryParse(value) ?? 0;
                });
              },
            ),
            if (_isSerial)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(
                  'Serial numbers are scrapped one unit at a time',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ),
            const SizedBox(height: 8),

            // Replenish checkbox.
            Row(
              children: [
                Checkbox(
                  value: replenishQty,
                  onChanged: (value) {
                    setState(() {
                      replenishQty = value ?? false;
                    });
                  },
                ),
                Flexible(
                  child: Text(
                    'Replenish Quantities',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
              ],
            ),

            if (errorMessage.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text(
                  errorMessage,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
