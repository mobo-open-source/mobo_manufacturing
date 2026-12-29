import 'package:flutter/material.dart';

import '../../BoM/model/bom_models.dart';
import '../../BoM/widgets/bom_dialogs.dart' show BomRowEdit;
import '../../BoM/widgets/bom_fields.dart';
import '../../MO/pages/MoForm/widgets/mo_form/dialogs/mo_dialog_kit.dart';
import '../model/work_center_models.dart';
import '../service/work_center_service.dart';
import 'work_center_time_field.dart';

/// Marks "Delete" in what the dialog pops.
const Object _deleteRow = Object();

/// Asks for a product capacity of a work center: which product (any product,
/// from Odoo 19), how many it can make at once, and the setup and cleanup it
/// needs. Returns null when closed without a choice.
///
/// When [initial] is given the dialog edits that row and offers *Delete*, like
/// the other row dialogs of the app.
Future<BomRowEdit<WorkCenterCapacity>?> showWorkCenterCapacityDialog(
  BuildContext context, {
  required WorkCenterService service,
  required int? companyId,
  required bool productRequired,
  WorkCenterCapacity? initial,
}) async {
  final result = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CapacityDialog(
      service: service,
      companyId: companyId,
      productRequired: productRequired,
      initial: initial,
    ),
  );
  if (identical(result, _deleteRow)) return const BomRowEdit.delete();
  if (result is! WorkCenterCapacity) return null;
  return BomRowEdit.save(result);
}

class _CapacityDialog extends StatefulWidget {
  final WorkCenterService service;
  final int? companyId;
  final bool productRequired;
  final WorkCenterCapacity? initial;

  const _CapacityDialog({
    required this.service,
    required this.companyId,
    required this.productRequired,
    required this.initial,
  });

  @override
  State<_CapacityDialog> createState() => _CapacityDialogState();
}

class _CapacityDialogState extends State<_CapacityDialog> {
  late final TextEditingController _capacity = TextEditingController(
    text: formatQuantity(widget.initial?.capacity ?? 1),
  );
  late final TextEditingController _setup = TextEditingController(
    text: formatQuantity(widget.initial?.timeStart ?? 0),
  );
  late final TextEditingController _cleanup = TextEditingController(
    text: formatQuantity(widget.initial?.timeStop ?? 0),
  );

  int? _productId;
  String _productName = '';
  String _uomName = '';

  bool get _isNew => widget.initial == null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _productId = initial.productId;
      _productName = initial.productName;
      _uomName = initial.uomName;
    }
  }

  @override
  void dispose() {
    _capacity.dispose();
    _setup.dispose();
    _cleanup.dispose();
    super.dispose();
  }

  /// Products the search returned, so a pick brings its unit.
  final Map<int, BomProductOption> _known = {};

  Future<List<BomChoice>> _searchProducts(String query) async {
    final found = await widget.service.searchProducts(
      query,
      companyId: widget.companyId,
    );
    for (final product in found) {
      _known[product.id] = product;
    }
    return [for (final product in found) BomChoice(product.id, product.name)];
  }

  double? get _capacityValue => parseDecimal(_capacity.text);
  double? get _setupValue => parseDecimal(_setup.text);
  double? get _cleanupValue => parseDecimal(_cleanup.text);

  bool get _isValid {
    final capacity = _capacityValue;
    final setup = _setupValue;
    final cleanup = _cleanupValue;
    if (capacity == null || capacity < 0) return false;
    if (setup == null || setup < 0 || cleanup == null || cleanup < 0) {
      return false;
    }
    return !widget.productRequired || _productId != null;
  }

  bool get _hasChanges {
    final initial = widget.initial;
    if (initial == null) return true;
    return _productId != initial.productId ||
        _capacityValue != initial.capacity ||
        _setupValue != initial.timeStart ||
        _cleanupValue != initial.timeStop;
  }

  void _submit() {
    final capacity = _capacityValue;
    final setup = _setupValue;
    final cleanup = _cleanupValue;
    if (capacity == null || setup == null || cleanup == null) return;

    final base = widget.initial ?? const WorkCenterCapacity();
    Navigator.of(context).pop(
      base.copyWith(
        productId: _productId,
        productName: _productName,
        clearProduct: _productId == null,
        uomName: _uomName,
        capacity: capacity,
        timeStart: setup,
        timeStop: cleanup,
      ),
    );
  }

  Widget _numberField(TextEditingController controller, String hint) =>
      TextField(
        controller: controller,
        onChanged: (_) => setState(() {}),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: decimalInputFormatters,
        style: moFieldTextStyle(context),
        decoration: moFieldDecoration(context, hint: hint),
      );

  @override
  Widget build(BuildContext context) {
    return MoAlertDialog(
      title: _isNew ? 'Add Capacity' : 'Edit Capacity',
      onClose: () => Navigator.of(context).pop(),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BomFieldLabel('Product', isRequired: widget.productRequired),
            BomLookupField(
              key: const ValueKey('capacityProduct'),
              selectedId: _productId,
              selectedLabel: _productName,
              // From Odoo 19 a capacity without a product holds for all.
              hint: widget.productRequired ? 'Select product' : 'All Products',
              allowClear: !widget.productRequired,
              search: _searchProducts,
              onChanged: (choice) => setState(() {
                _productId = choice?.id;
                _productName = choice?.name ?? '';
                _uomName = choice == null
                    ? ''
                    : (_known[choice.id]?.uomName ?? '');
              }),
            ),
            const SizedBox(height: 16),
            const BomFieldLabel('Capacity', isRequired: true),
            _numberField(_capacity, '1'),
            if (_uomName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Pieces at once, in $_uomName',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white54
                        : Colors.black45,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            const BomFieldLabel('Setup Time'),
            WorkCenterTimeField(
              controller: _setup,
              inDialog: true,
              onPicked: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            const BomFieldLabel('Cleanup Time'),
            WorkCenterTimeField(
              controller: _cleanup,
              inDialog: true,
              onPicked: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: MoDialogActions(
        cancelLabel: _isNew ? 'Cancel' : 'Delete',
        onCancel: _isNew
            ? () => Navigator.of(context).pop()
            : () => Navigator.of(context).pop(_deleteRow),
        actions: [
          MoDialogAction(
            _isNew ? 'Add' : 'Save',
            _isValid && _hasChanges ? _submit : null,
          ),
        ],
      ),
    );
  }
}
