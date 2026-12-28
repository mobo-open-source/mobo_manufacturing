import 'package:flutter/material.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import '../../../../../../globals.dart';
import '../../../../../../shared/widgets/confirmation_dialog_widget.dart';
import '../../../../../../shared/widgets/edit_dropdown_field.dart';
import '../../../../../../shared/widgets/field_label.dart';

import '../../../models/product.dart';
import '../../../models/stock_move.dart';
import 'mo_dialog_kit.dart';
import '../../../../../../shared/widgets/dialog_heading.dart';
import '../../../../../../shared/widgets/mobo/mobo_theme.dart';

/// Dialog for editing an existing component/product line (stock move) in a Manufacturing Order.
///
/// Features:
/// • Pre-filled product selection (dropdown) and quantities
/// • Allows changing product, "To Consume" quantity, and (if not draft) produced "Quantity"
/// • "Delete" button to remove the line entirely, after asking to confirm
/// • Validates product selection
/// • Shows loading indicator during save/delete
/// • Calls `onSave` or `onDelete` and waits for it: closed when it went through,
///   left open with what was entered, and the reason, when it did not
class EditProductLineDialog extends StatefulWidget {
  final StockMove product;
  final int index;
  final List<Product> products;
  final bool isDraft;

  /// Callback when user saves changes
  /// Parameters: (newProductId, newProductName, newQuantity, newToConsume)
  /// Completes with why it could not be saved, or null when it was.
  final Future<String?> Function(int, String, double, double) onSave;

  /// Callback when the user confirmed deleting this line. Completes with why it
  /// could not be deleted, or null when it was.
  final Future<String?> Function() onDelete;

  /// Opens the line's lot/serial numbers. Offered for tracked components,
  /// whose consumed quantity comes from those lots rather than being typed.
  final VoidCallback? onManageLots;

  const EditProductLineDialog({
    super.key,
    required this.product,
    required this.index,
    required this.products,
    required this.isDraft,
    required this.onSave,
    required this.onDelete,
    this.onManageLots,
  });

  @override
  State<EditProductLineDialog> createState() => _EditProductLineDialogState();
}

class _EditProductLineDialogState extends State<EditProductLineDialog> {
  final TextEditingController qtyController = TextEditingController();
  final TextEditingController qtyToConsumeController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  int? selectedMo;
  String? selectedMoName;
  String errorMessage = '';
  bool isLoading = false;

  @override
  void initState() {
    super.initState();
    // Initialize fields from the existing stock move
    qtyController.text = widget.product.quantity.toString();
    qtyToConsumeController.text = widget.product.toConsume.toString();
    selectedMo = widget.product.productId?[0];
    selectedMoName = widget.product.productId?[1];
  }

  @override
  void dispose() {
    qtyController.dispose();
    qtyToConsumeController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Whether any field actually differs from the stock move this dialog
  /// opened with — Save stays disabled until something has, so a no-op edit
  /// can't dispatch a pointless write.
  bool get _hasChanges {
    final currentToConsume =
        double.tryParse(qtyToConsumeController.text.trim()) ??
        widget.product.toConsume;
    if (selectedMo != widget.product.productId?[0]) return true;
    if (currentToConsume != widget.product.toConsume) return true;
    if (!widget.isDraft && !_isTracked) {
      final currentQty =
          double.tryParse(qtyController.text.trim()) ?? widget.product.quantity;
      if (currentQty != widget.product.quantity) return true;
    }
    return false;
  }

  /// Whether the required fields hold valid values — a product, and a "To
  /// Consume" quantity greater than zero. Without this, clearing the
  /// quantity to empty/zero still counted as "a change" and left Save
  /// enabled with an invalid value.
  bool get _isValid {
    if (selectedMo == null) return false;
    final toConsume = double.tryParse(qtyToConsumeController.text.trim());
    return toConsume != null && toConsume > 0;
  }

  bool get _canSave => _isValid && _hasChanges;

  /// A lot/serial-tracked component is consumed through its lot lines (as in
  /// Odoo 17, where its Quantity is read-only), so the quantity is not typed.
  bool get _isTracked => widget.product.isTracked;

  /// 3 rather than 3.0, 2.5 as is.
  static String _plain(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  /// Saves the line and waits for Odoo's answer.
  Future<void> _save() async {
    // Re-checked here rather than trusting `_canSave` from when the button was
    // built — a rapid clear-then-tap can null the selection in between, and a
    // bare `!` on that crashes.
    final productId = selectedMo;
    if (productId == null || isLoading || !_canSave) return;

    setState(() {
      isLoading = true;
      errorMessage = '';
    });
    final error = await widget.onSave(
      productId,
      selectedMoName ?? 'Unnamed',
      double.tryParse(qtyController.text.trim()) ?? 0.0,
      double.tryParse(qtyToConsumeController.text.trim()) ?? 0.0,
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      _showError(error);
    }
  }

  /// Asks first, then deletes the line; the question stays up, its button
  /// loading, until Odoo has answered.
  Future<void> _delete() async {
    final name = widget.product.productId?[1]?.toString() ?? 'This component';
    String? error;
    final deleted = await ConfirmationDialogWidget.show(
      context: context,
      title: 'Delete Component?',
      subTitle: '$name will be removed from this manufacturing order.',
      negativeButtonText: 'Cancel',
      positiveButtonText: 'Delete',
      busyLabel: 'Deleting...',
      onConfirm: () async {
        error = await widget.onDelete();
        return error == null;
      },
    );
    if (!mounted) return;
    if (deleted == true) {
      Navigator.of(context).pop();
    } else if (error != null) {
      _showError(error!);
    }
  }

  /// Shows why the line was not changed, above the fields and in view.
  void _showError(String message) {
    setState(() {
      isLoading = false;
      errorMessage = message;
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) =>
      // A request in flight is not walked away from halfway.
      PopScope(canPop: !isLoading, child: _buildDialog(context));

  Widget _buildDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final height = MediaQuery.of(context).size.height;
    return AlertDialog(
      backgroundColor: MoboTheme.surface(isDark),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      // AlertDialog's default `insetPadding` (40px each side) was capping
      // this dialog's width below what `content`'s own `width` below asks
      // for, making it render noticeably narrower than the rest of the
      // app's dialogs.
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      titlePadding: EdgeInsets.zero,
      title: DialogHeading(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Edit Product Line',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
            ),
            // Same close icon as the other MO dialogs (`MoAlertDialog`). Held
            // back while a save or delete is under way, which closes the dialog
            // itself.
            SizedBox(
              width: 28,
              height: 28,
              child: Theme(
                data: Theme.of(context).copyWith(
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: IconButton(
                  tooltip: 'Close',
                  onPressed: isLoading
                      ? null
                      : () => Navigator.of(context).pop(),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.close,
                    size: 20,
                    color: MoDialogStyle.muted(isDark),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      content: SizedBox(
        // Dynamic height: larger when error is shown or when Quantity field is visible
        height:
            (widget.isDraft
                ? height * 0.23
                : (_isTracked
                      // Room for the lot/serial block and its button.
                      ? height * 0.5
                      : height * 0.30)) +
            (errorMessage.isNotEmpty ? height * 0.09 : 0),
        width: MediaQuery.of(context).size.width * 0.9,
        child: Stack(
          children: [
            SingleChildScrollView(
              controller: _scrollController,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(height: 10),

                  // Why the last save or delete did not go through
                  if (errorMessage.isNotEmpty) ...[
                    MoInlineMessage(text: errorMessage),
                    const SizedBox(height: 16),
                  ],

                  // ─── Product Selection ────────────────────────────────────────
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FieldLabel(
                        text: "Product",
                        isRequired: true,
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: isDark ? Colors.white60 : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 5),
                      EditDropdownField(
                        fieldName: 'Product',
                        idNotNameShow: true,
                        isFieldEdit: true,
                        items: widget.products.map((p) => p.toJson()).toList(),
                        value: widget.products
                            .firstWhere(
                              (element) => element.id == selectedMo,
                              orElse: () => Product(id: 0, name: ''),
                            )
                            .toJson(),
                        onChanged: (value) {
                          setState(() {
                            selectedMo = value?['id'];
                            selectedMoName = value?['name'];
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // ─── To Consume Quantity ──────────────────────────────────────
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FieldLabel(
                        text: "To Consume QTY",
                        isRequired: true,
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: isDark ? Colors.white60 : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 5),
                      TextField(
                        controller: qtyToConsumeController,
                        onChanged: (_) => setState(() {}),
                        style: moFieldTextStyle(context),
                        decoration: moFieldDecoration(
                          context,
                          hint: 'Add Consume QTY',
                        ),
                        keyboardType: TextInputType.number,
                      ),
                    ],
                  ),

                  // ─── Lot/Serial Numbers (tracked components) ─────────────────
                  if (!widget.isDraft && _isTracked) ...[
                    const SizedBox(height: 16),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.product.isSerialTracked
                              ? 'Serial Numbers'
                              : 'Lot/Serial Numbers',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white60 : Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${widget.product.lotIds.length} selected · '
                          'Consumed ${_plain(widget.product.quantity ?? 0)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'The consumed quantity follows the lot/serial '
                          'numbers chosen for this component.',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                        if (widget.onManageLots != null) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Navigator.of(context).pop();
                                widget.onManageLots!();
                              },
                              icon: const Icon(
                                Icons.qr_code_2_rounded,
                                size: 18,
                              ),
                              label: const Text(
                                'Manage lot/serial numbers',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppStyle.primaryColor,
                                side: BorderSide(color: AppStyle.primaryColor),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],

                  // ─── Produced Quantity (only when not draft) ──────────────────
                  if (!widget.isDraft && !_isTracked) ...[
                    const SizedBox(height: 16),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Quantity",
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white60 : Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 5),
                        TextField(
                          controller: qtyController,
                          onChanged: (_) => setState(() {}),
                          style: moFieldTextStyle(context),
                          decoration: moFieldDecoration(
                            context,
                            hint: 'Quantity',
                          ),
                          keyboardType: TextInputType.number,
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                ],
              ),
            ),

            // Loading overlay during save; the fields stay as they are
            if (isLoading)
              Positioned.fill(
                child: AbsorbPointer(
                  child: Center(
                    child: LoadingAnimationWidget.staggeredDotsWave(
                      color: AppStyle.primaryColor,
                      size: 50,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        Row(
          children: [
            // ─── Delete Button ─────────────────────────────────────────────
            Expanded(
              child: OutlinedButton.icon(
                onPressed: isLoading ? null : _delete,
                label: Text(
                  'Delete',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppStyle.primaryColor,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppStyle.primaryColor,
                  backgroundColor: Colors.transparent,
                  side: BorderSide(color: AppStyle.primaryColor),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8.0),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),

            // ─── Save Button ───────────────────────────────────────────────
            // Disabled until a product is picked AND at least one field
            // actually differs from the stock move this dialog opened with.
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _canSave && !isLoading ? _save : null,
                label: Text(
                  'Save',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppStyle.primaryColor,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: MoboTheme.disabledButtonFillOn(
                    isDark,
                  ),
                  disabledForegroundColor: MoboTheme.disabledButtonText,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
