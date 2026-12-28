import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../MO/pages/MoForm/widgets/mo_form/dialogs/mo_dialog_kit.dart';
import '../../core/security/app_lock.dart';
import '../../shared/widgets/duration_picker_sheet.dart';
import '../../shared/widgets/mobo/mobo_checkbox.dart';
import '../../shared/widgets/mobo/mobo_select_field.dart';
import '../model/bom_models.dart';
import '../service/bom_payload.dart';
import '../service/bom_schema.dart';
import '../service/bom_service.dart';
import 'bom_fields.dart';

/// What the row dialogs need to know about the form they were opened from: the
/// server's fields, what the user may do, and the bill of materials as it is
/// being edited.
class BomFormScope {
  final BomSchema schema;
  final BomCapabilities capabilities;
  final int? companyId;

  /// The finished product, whose variants a row can be limited to.
  final int? templateId;

  /// The type of the bill of materials: a kit and a manufactured one have
  /// operations, only a manufactured one has by-products.
  final String type;

  /// Whether the bill of materials is for all variants. Once it is for one,
  /// a row cannot be limited to variants too (Odoo refuses both).
  final bool variantFree;

  /// The operations of the bill of materials as edited, saved or not.
  final List<BomOperation> operations;

  /// The "Custom Operation Dependencies" switch of the bill of materials.
  final bool allowDependencies;

  const BomFormScope({
    required this.schema,
    required this.capabilities,
    this.companyId,
    this.templateId,
    this.type = 'normal',
    this.variantFree = true,
    this.operations = const [],
    this.allowDependencies = false,
  });

  /// Whether rows can say which operation they belong to.
  bool get showsOperationChoice =>
      capabilities.hasRoutings && bomShowsOperations(type);

  /// The operations a row can be tied to: the saved ones, which are the only
  /// ones Odoo has an id for.
  List<BomOperation> get savedOperations => [
    for (final operation in operations)
      if (operation.id != null) operation,
  ];

  /// Operations added in this session, which a row cannot refer to until the
  /// bill of materials is saved.
  bool get hasUnsavedOperations =>
      operations.any((operation) => operation.id == null);

  /// Whether rows can be limited to variants of the finished product.
  bool get canPickVariants =>
      capabilities.hasVariants && variantFree && templateId != null;
}

/// The operation choices of [scope] as select options.
List<MoboSelectOption<int>> _operationOptions(
  List<BomOperation> operations, {
  int? except,
}) => [
  for (final operation in operations)
    if (operation.id case final id? when id != except)
      MoboSelectOption<int>(value: id, label: operation.name),
];

/// A hint under a row's operation field when some operations are not saved
/// yet.
const String _unsavedOperationsHint =
    'Operations added now can be chosen after the bill of materials is saved.';

/// A multi-select of the variant values a row applies to, loaded on demand.
class _VariantsField extends StatefulWidget {
  final BomService service;
  final int templateId;
  final List<int> selected;
  final ValueChanged<List<int>> onChanged;

  const _VariantsField({
    required this.service,
    required this.templateId,
    required this.selected,
    required this.onChanged,
  });

  @override
  State<_VariantsField> createState() => _VariantsFieldState();
}

class _VariantsFieldState extends State<_VariantsField> {
  List<BomChoice> _choices = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final choices = await widget.service.attributeValueChoices(
        widget.templateId,
      );
      if (!mounted) return;
      setState(() {
        _choices = choices;
        _loading = false;
      });
    } catch (_) {
      // Without the list the field only keeps what was chosen; saving must
      // not depend on it.
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Nothing to choose from (the product has no variants): the field would
    // only be a dead end.
    if (!_loading && _choices.isEmpty && widget.selected.isEmpty) {
      return const SizedBox.shrink();
    }

    final known = {for (final choice in _choices) choice.id: choice.name};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const BomFieldLabel('Apply on Variants'),
        MoboMultiSelectField<int>(
          key: const ValueKey('rowVariants'),
          hintText: _loading ? 'Loading…' : 'All variants',
          panelTitle: 'Apply on Variants',
          options: [
            for (final id in {...known.keys, ...widget.selected})
              MoboSelectOption<int>(value: id, label: known[id] ?? 'Value $id'),
          ],
          selected: widget.selected,
          onChanged: widget.onChanged,
        ),
      ],
    );
  }
}

/// What a row dialog decided: a row to keep (new, or changed), or that the row
/// it was editing is to be removed.
///
/// The dialogs are the manufacturing order's: *Cancel* and *Add* to add a row,
/// *Delete* and *Save* to edit one.
class BomRowEdit<T extends Object> {
  /// The row to keep; null when [deleted].
  final T? value;

  /// Whether the edited row is to be removed.
  final bool deleted;

  const BomRowEdit.save(T this.value) : deleted = false;

  const BomRowEdit.delete() : value = null, deleted = true;
}

/// What the component / by-product dialog hands back.
class BomRowResult {
  final BomProductOption product;
  final double quantity;
  final BomChoice? uom;

  /// Only for a by-product.
  final double costShare;

  /// The operation the row belongs to; null when any.
  final BomChoice? operation;

  /// Only for a component (Odoo 17 and 18).
  final bool manualConsumption;
  final List<int> attributeValueIds;

  const BomRowResult({
    required this.product,
    required this.quantity,
    this.uom,
    this.costShare = 0,
    this.operation,
    this.manualConsumption = false,
    this.attributeValueIds = const [],
  });
}

/// The operation of a dialog's result as [BomComponent.copyWith] takes it.
({int? id, String name}) _operationOf(BomChoice? operation) =>
    (id: operation?.id, name: operation?.name ?? '');

/// Whether two choices hold the same ids, regardless of their order.
bool _sameIds(List<int> a, List<int> b) {
  final left = a.toSet();
  final right = b.toSet();
  return left.length == right.length && left.containsAll(right);
}

/// A muted line of explanation under a dialog field.
class _DialogHint extends StatelessWidget {
  final String text;

  const _DialogHint(this.text);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        color: isDark ? Colors.grey[500] : Colors.grey[600],
      ),
    );
  }
}

/// Marks "Delete" in what the dialogs pop.
const Object _deleteRow = Object();

/// The unit a row is measured in, or null when it has none — built without
/// asserting that an optional id is there.
BomChoice? _unitOf(int? id, String? name) =>
    id == null ? null : BomChoice(id, name ?? '');

/// Asks for a component of a bill of materials: which product, how much, in
/// which unit. Returns null when closed without a choice.
///
/// When [initial] is given the dialog edits that row and offers *Delete*.
/// [finishedTemplateId] keeps the finished product out of the search — it
/// cannot be consumed by its own bill of materials.
Future<BomRowEdit<BomComponent>?> showBomComponentDialog(
  BuildContext context, {
  required BomService service,
  required BomFormScope scope,
  BomComponent? initial,
}) async {
  final result = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BomRowDialog(
      title: initial == null ? 'Add Component' : 'Edit Component',
      isNew: initial == null,
      service: service,
      scope: scope,
      isByproduct: false,
      initialOperation: initial?.operationId == null
          ? null
          : BomChoice(initial?.operationId ?? 0, initial?.operationName ?? ''),
      initialManualConsumption: initial?.manualConsumption ?? false,
      initialAttributeValueIds: initial?.attributeValueIds ?? const [],
      initialProduct: initial == null
          ? null
          : BomProductOption(
              id: initial.productId,
              name: initial.productName,
              templateId: initial.productTemplateId,
            ),
      initialQuantity: initial?.quantity ?? 1,
      initialUom: _unitOf(initial?.uomId, initial?.uomName),
    ),
  );
  if (identical(result, _deleteRow)) return const BomRowEdit.delete();
  if (result is! BomRowResult) return null;

  final base =
      initial ??
      BomComponent(
        productId: result.product.id,
        productName: result.product.name,
      );
  return BomRowEdit.save(
    base.copyWith(
      productId: result.product.id,
      productName: result.product.name,
      productTemplateId: result.product.templateId,
      quantity: result.quantity,
      uomId: result.uom?.id,
      uomName: result.uom?.name,
      operation: _operationOf(result.operation),
      manualConsumption: result.manualConsumption,
      attributeValueIds: result.attributeValueIds,
    ),
  );
}

/// Asks for a by-product of a bill of materials. Returns null when closed
/// without a choice.
Future<BomRowEdit<BomByproduct>?> showBomByproductDialog(
  BuildContext context, {
  required BomService service,
  required BomFormScope scope,
  BomByproduct? initial,
}) async {
  final result = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BomRowDialog(
      title: initial == null ? 'Add By-product' : 'Edit By-product',
      isNew: initial == null,
      service: service,
      scope: scope,
      isByproduct: true,
      initialOperation: initial?.operationId == null
          ? null
          : BomChoice(initial?.operationId ?? 0, initial?.operationName ?? ''),
      initialAttributeValueIds: initial?.attributeValueIds ?? const [],
      initialProduct: initial == null
          ? null
          : BomProductOption(
              id: initial.productId,
              name: initial.productName,
              templateId: initial.productTemplateId,
            ),
      initialQuantity: initial?.quantity ?? 1,
      initialUom: _unitOf(initial?.uomId, initial?.uomName),
      initialCostShare: initial?.costShare ?? 0,
    ),
  );
  if (identical(result, _deleteRow)) return const BomRowEdit.delete();
  if (result is! BomRowResult) return null;

  final base =
      initial ??
      BomByproduct(
        productId: result.product.id,
        productName: result.product.name,
      );
  return BomRowEdit.save(
    base.copyWith(
      productId: result.product.id,
      productName: result.product.name,
      productTemplateId: result.product.templateId,
      quantity: result.quantity,
      uomId: result.uom?.id,
      uomName: result.uom?.name,
      costShare: result.costShare,
      operation: _operationOf(result.operation),
      attributeValueIds: result.attributeValueIds,
    ),
  );
}

/// The dialog behind both of the above: they ask the same things, and a
/// by-product additionally has its cost share.
class _BomRowDialog extends StatefulWidget {
  final String title;

  /// Whether this adds a row, rather than editing one.
  final bool isNew;
  final BomService service;
  final BomFormScope scope;
  final bool isByproduct;
  final BomProductOption? initialProduct;
  final double initialQuantity;
  final BomChoice? initialUom;
  final double initialCostShare;
  final BomChoice? initialOperation;
  final bool initialManualConsumption;
  final List<int> initialAttributeValueIds;

  const _BomRowDialog({
    required this.title,
    required this.isNew,
    required this.service,
    required this.scope,
    required this.isByproduct,
    required this.initialProduct,
    required this.initialQuantity,
    required this.initialUom,
    this.initialCostShare = 0,
    this.initialOperation,
    this.initialManualConsumption = false,
    this.initialAttributeValueIds = const [],
  });

  @override
  State<_BomRowDialog> createState() => _BomRowDialogState();
}

class _BomRowDialogState extends State<_BomRowDialog> {
  late final TextEditingController _quantity = TextEditingController(
    text: formatQuantity(widget.initialQuantity),
  );
  late final TextEditingController _costShare = TextEditingController(
    text: formatQuantity(widget.initialCostShare),
  );

  /// Products the search returned, so a pick brings its unit and template.
  final Map<int, BomProductOption> _known = {};

  BomProductOption? _product;
  BomChoice? _uom;
  List<BomChoice> _uomChoices = const [];
  bool _loadingUnits = false;
  String? _error;

  BomChoice? _operation;
  bool _manualConsumption = false;
  List<int> _attributeValueIds = const [];

  BomSchema get _schema => widget.scope.schema;

  /// Whether the row can be tied to one of the operations.
  bool get _showsOperation =>
      widget.scope.showsOperationChoice &&
      (widget.isByproduct
          ? _schema.byproductHasOperation
          : _schema.lineHasOperation);

  /// Whether the row can be limited to variants of the finished product.
  bool get _showsVariants =>
      widget.scope.canPickVariants &&
      (widget.isByproduct
          ? _schema.byproductHasVariants
          : _schema.lineHasVariants);

  /// Whether the component can be marked as consumed by hand (17 and 18).
  bool get _showsManualConsumption =>
      !widget.isByproduct && _schema.hasManualConsumption;

  @override
  void initState() {
    super.initState();
    final product = widget.initialProduct;
    _product = product;
    _uom = widget.initialUom;
    _operation = widget.initialOperation;
    _manualConsumption = widget.initialManualConsumption;
    _attributeValueIds = widget.initialAttributeValueIds;
    if (product != null) _loadUnits(product.id);
  }

  @override
  void dispose() {
    _quantity.dispose();
    _costShare.dispose();
    super.dispose();
  }

  /// Loads the units the product may be measured in, when the user can pick
  /// one at all (Odoo hides the field without `uom.group_uom`).
  Future<void> _loadUnits(int productId) async {
    setState(() => _loadingUnits = true);
    try {
      final units = await widget.service.uomChoices(productId);
      if (!mounted || _product?.id != productId) return;
      setState(() {
        _uomChoices = units;
        _loadingUnits = false;
      });
    } catch (_) {
      // The unit stays the product's own: a failed list must not block adding.
      if (!mounted) return;
      setState(() => _loadingUnits = false);
    }
  }

  Future<List<BomChoice>> _searchProducts(String query) async {
    final found = await widget.service.searchComponents(
      query,
      companyId: widget.scope.companyId,
      excludeTemplateId: widget.scope.templateId,
    );
    for (final product in found) {
      _known[product.id] = product;
    }
    return [for (final product in found) BomChoice(product.id, product.name)];
  }

  void _onProductPicked(BomChoice? choice) {
    final product = choice == null ? null : _known[choice.id];
    setState(() {
      _error = null;
      _product = choice == null
          ? null
          : (product ?? BomProductOption(id: choice.id, name: choice.name));
      // A new product brings its own unit; the old choice may not exist for it.
      _uom = _unitOf(product?.uomId, product?.uomName);
      _uomChoices = const [];
    });
    if (choice != null) _loadUnits(choice.id);
  }

  double? get _quantityValue => parseDecimal(_quantity.text);

  double? get _costShareValue =>
      widget.isByproduct ? parseDecimal(_costShare.text) : 0;

  /// Whether the required fields hold valid values.
  bool get _isValid {
    final quantity = _quantityValue;
    return _product != null &&
        quantity != null &&
        quantity >= 0 &&
        _costShareValue != null;
  }

  /// Whether anything differs from what the dialog opened with — saving stays
  /// off until it does, so a no-op edit cannot be submitted.
  bool get _hasChanges =>
      widget.isNew ||
      _product?.id != widget.initialProduct?.id ||
      _quantityValue != widget.initialQuantity ||
      _uom?.id != widget.initialUom?.id ||
      _costShareValue != widget.initialCostShare ||
      _operation?.id != widget.initialOperation?.id ||
      _manualConsumption != widget.initialManualConsumption ||
      !_sameIds(_attributeValueIds, widget.initialAttributeValueIds);

  void _submit() {
    final product = _product;
    final quantity = _quantityValue;
    final costShare = _costShareValue;
    if (product == null || quantity == null || costShare == null) return;

    if (widget.isByproduct && (costShare < 0 || costShare > 100)) {
      setState(() => _error = 'The cost share must be between 0 and 100.');
      return;
    }

    Navigator.of(context).pop(
      BomRowResult(
        product: product,
        quantity: quantity,
        uom: _uom,
        costShare: costShare,
        operation: _operation,
        manualConsumption: _manualConsumption,
        attributeValueIds: _attributeValueIds,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uom = _uom;
    final error = _error;

    return MoAlertDialog(
      title: widget.title,
      onClose: () => Navigator.of(context).pop(),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const BomFieldLabel('Product', isRequired: true),
            BomLookupField(
              selectedId: _product?.id,
              selectedLabel: _product?.name ?? '',
              hint: 'Select product',
              allowClear: false,
              search: _searchProducts,
              onChanged: _onProductPicked,
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const BomFieldLabel('Quantity', isRequired: true),
                      TextField(
                        controller: _quantity,
                        onChanged: (_) => setState(() => _error = null),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: decimalInputFormatters,
                        style: moFieldTextStyle(context),
                        decoration: moFieldDecoration(
                          context,
                          hint: 'Add Quantity',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const BomFieldLabel('Unit'),
                      // Beside the quantity, as in Odoo: it starts as the
                      // product's own unit and can be any unit of its family.
                      MoboSingleSelectField<int>(
                        key: const ValueKey('rowUnit'),
                        selected: uom?.id,
                        selectedLabel: uom?.name,
                        options: [
                          for (final unit in _uomChoices)
                            MoboSelectOption<int>(
                              value: unit.id,
                              label: unit.name,
                              detail: unit.detail,
                            ),
                        ],
                        allowClear: false,
                        enabled: _product != null && _uomChoices.isNotEmpty,
                        hintText: _loadingUnits ? 'Loading…' : 'Unit',
                        panelTitle: 'Select unit',
                        // Every unit of the server can be offered: type to find one.
                        searchable: true,
                        onChanged: (id) {
                          final unit = _uomChoices
                              .where((unit) => unit.id == id)
                              .firstOrNull;
                          if (unit != null) setState(() => _uom = unit);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.isByproduct) ...[
              const SizedBox(height: 16),
              const BomFieldLabel('Cost Share (%)'),
              TextField(
                controller: _costShare,
                onChanged: (_) => setState(() => _error = null),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: decimalInputFormatters,
                style: moFieldTextStyle(context),
                decoration: moFieldDecoration(context, hint: '0'),
              ),
            ],
            if (_showsOperation) ...[
              const SizedBox(height: 16),
              BomFieldLabel(
                widget.isByproduct
                    ? 'Produced in Operation'
                    : 'Consumed in Operation',
              ),
              MoboSingleSelectField<int>(
                key: const ValueKey('rowOperation'),
                selected: _operation?.id,
                selectedLabel: _operation?.name,
                options: _operationOptions(widget.scope.savedOperations),
                hintText: 'Any operation',
                panelTitle: 'Operation',
                onChanged: (id) => setState(() {
                  final operation = widget.scope.savedOperations
                      .where((operation) => operation.id == id)
                      .firstOrNull;
                  _operation = operation == null || id == null
                      ? null
                      : BomChoice(id, operation.name);
                }),
              ),
              if (widget.scope.hasUnsavedOperations) ...[
                const SizedBox(height: 6),
                const _DialogHint(_unsavedOperationsHint),
              ],
            ],
            if (_showsVariants)
              _VariantsField(
                service: widget.service,
                templateId: widget.scope.templateId ?? 0,
                selected: _attributeValueIds,
                onChanged: (ids) => setState(() => _attributeValueIds = ids),
              ),
            if (_showsManualConsumption) ...[
              const SizedBox(height: 8),
              MoboCheckboxTile(
                key: const ValueKey('rowManualConsumption'),
                title: 'Manual Consumption',
                value: _manualConsumption,
                checkboxAtEnd: true,
                onChanged: (value) =>
                    setState(() => _manualConsumption = value),
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: 12),
              MoInlineMessage(text: error),
            ],
          ],
        ),
      ),
      // A new row: Cancel and Add. An existing one: Delete and Save, like the
      // manufacturing order's component dialog.
      actions: MoDialogActions(
        cancelLabel: widget.isNew ? 'Cancel' : 'Delete',
        onCancel: widget.isNew
            ? () => Navigator.of(context).pop()
            : () => Navigator.of(context).pop(_deleteRow),
        actions: [
          MoDialogAction(
            widget.isNew ? 'Add' : 'Save',
            _isValid && _hasChanges ? _submit : null,
          ),
        ],
      ),
    );
  }
}

/// Asks for an operation of a bill of materials — the manufacturing order's
/// *Add Work Order* dialog: a name, the work center it is done at and how long
/// it takes — with the rest of Odoo's operation form: how the duration is
/// worked out, what it waits for, the variants it applies to and its
/// worksheet. Returns null when closed without a choice.
///
/// When [initial] is given the dialog edits that operation and offers *Delete*.
Future<BomRowEdit<BomOperation>?> showBomOperationDialog(
  BuildContext context, {
  required BomService service,
  required BomFormScope scope,
  BomOperation? initial,
}) async {
  final result = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _BomOperationDialog(service: service, scope: scope, initial: initial),
  );
  if (identical(result, _deleteRow)) return const BomRowEdit.delete();
  if (result is! BomOperation) return null;
  return BomRowEdit.save(result);
}

class _BomOperationDialog extends StatefulWidget {
  final BomService service;
  final BomFormScope scope;
  final BomOperation? initial;

  const _BomOperationDialog({
    required this.service,
    required this.scope,
    required this.initial,
  });

  @override
  State<_BomOperationDialog> createState() => _BomOperationDialogState();
}

class _BomOperationDialogState extends State<_BomOperationDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial?.name ?? '',
  );

  /// The duration as `HH:MM`, the format of the duration picker and of every
  /// duration in the manufacturing order.
  late final TextEditingController _duration = TextEditingController(
    text: formatClock(widget.initial?.durationMinutes ?? 60),
  );
  late final TextEditingController _timeBatch = TextEditingController(
    text: '${widget.initial?.timeModeBatch ?? 10}',
  );
  late final TextEditingController _note = TextEditingController(
    text: widget.initial?.worksheetNote ?? '',
  );
  late final TextEditingController _slide = TextEditingController(
    text: widget.initial?.worksheetSlide ?? '',
  );

  int? _workcenterId;
  String _workcenterName = '';
  String _timeMode = 'manual';
  String? _costMode;
  List<int> _blockedBy = const [];
  List<int> _attributeValueIds = const [];
  String? _worksheetType;
  String? _pdf;
  String _pdfName = '';
  String? _error;

  bool get _isNew => widget.initial == null;

  BomSchema get _schema => widget.scope.schema;

  /// The other operations of the bill of materials this one can wait for: the
  /// saved ones, which are the only ones Odoo has an id for.
  List<BomOperation> get _otherOperations => [
    for (final operation in widget.scope.savedOperations)
      if (operation.id != widget.initial?.id) operation,
  ];

  bool get _showsBlockedBy =>
      _schema.hasBlockedBy &&
      widget.scope.allowDependencies &&
      _otherOperations.isNotEmpty;

  bool get _showsVariants =>
      _schema.operationHasVariants && widget.scope.canPickVariants;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _workcenterId = initial.workcenterId;
      _workcenterName = initial.workcenterName;
      _timeMode = initial.timeMode;
      _costMode = initial.costMode;
      _blockedBy = initial.blockedByIds;
      _attributeValueIds = initial.attributeValueIds;
      _worksheetType = initial.worksheetType;
      _pdf = initial.worksheetPdf;
      _pdfName = initial.worksheetPdfName;
    } else {
      // What Odoo's form starts a new operation as.
      _costMode = _schema.costModeOptions.containsKey('actual')
          ? 'actual'
          : _schema.costModeOptions.keys.firstOrNull;
      _worksheetType = _schema.worksheetTypeOptions.containsKey('text')
          ? 'text'
          : _schema.worksheetTypeOptions.keys.firstOrNull;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _duration.dispose();
    _timeBatch.dispose();
    _note.dispose();
    _slide.dispose();
    super.dispose();
  }

  double? get _minutes => minutesFromClock(_duration.text);

  int? get _batchValue => int.tryParse(_timeBatch.text.trim());

  /// A computed duration needs the number of work orders it is based on.
  bool get _batchValid =>
      !_schema.hasTimeMode || _timeMode != 'auto' || (_batchValue ?? 0) > 0;

  bool get _isValid =>
      _name.text.trim().isNotEmpty &&
      _workcenterId != null &&
      _minutes != null &&
      _batchValid;

  /// The operation the fields hold now, over what the dialog opened with.
  BomOperation _build() {
    final base =
        widget.initial ??
        const BomOperation(name: '', workcenterId: 0, workcenterName: '');
    return base.copyWith(
      name: _name.text.trim(),
      workcenterId: _workcenterId,
      workcenterName: _workcenterName,
      durationMinutes: _minutes,
      timeMode: _timeMode,
      timeModeBatch: _batchValue ?? base.timeModeBatch,
      costMode: _costMode,
      blockedByIds: _blockedBy,
      attributeValueIds: _attributeValueIds,
      worksheetType: _worksheetType,
      worksheetNote: _note.text,
      worksheetSlide: _slide.text.trim(),
      pdf: _pdf == null ? null : (data: _pdf ?? '', name: _pdfName),
    );
  }

  bool get _hasChanges {
    final initial = widget.initial;
    return initial == null || _build() != initial;
  }

  Future<void> _pickDuration() async {
    final picked = await showDurationPickerSheet(
      context,
      initial: _duration.text,
    );
    if (picked == null || !mounted) return;
    setState(() => _duration.text = picked);
  }

  Future<void> _pickPdf() async {
    final picked = await AppLock.errand(
      () => FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        withData: true,
      ),
    );
    final file = picked?.files.firstOrNull;
    final bytes = file?.bytes;
    if (file == null || bytes == null || !mounted) return;
    setState(() {
      _pdf = base64Encode(bytes);
      _pdfName = file.name;
      _error = null;
    });
  }

  void _submit() {
    if (_workcenterId == null || _minutes == null) return;

    // The worksheet is what its kind says: a link to a slide, or a file.
    if (_worksheetType == 'google_slide' && _slide.text.trim().isEmpty) {
      setState(() => _error = 'Add the Google Slide link of the worksheet.');
      return;
    }
    if (_worksheetType == 'pdf' && _pdf == null && widget.initial == null) {
      setState(() => _error = 'Upload the PDF of the worksheet.');
      return;
    }

    Navigator.of(context).pop(_build());
  }

  Widget _optionField(
    String label,
    Map<String, String> options,
    String? value,
    ValueChanged<String> onChanged, {
    Key? key,
  }) {
    // A value the server no longer lists stays visible, so it is not silently
    // swapped for another on save.
    final entries = {
      ...options,
      if (value != null && !options.containsKey(value)) value: value,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BomFieldLabel(label),
        MoboSingleSelectField<String>(
          key: key,
          selected: value,
          options: [
            for (final entry in entries.entries)
              MoboSelectOption<String>(value: entry.key, label: entry.value),
          ],
          allowClear: false,
          panelTitle: label,
          onChanged: (picked) {
            if (picked != null) setState(() => onChanged(picked));
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final worksheetType = _worksheetType;

    return MoAlertDialog(
      title: _isNew ? 'Add Operation' : 'Edit Operation',
      onClose: () => Navigator.of(context).pop(),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const BomFieldLabel('Operation', isRequired: true),
            TextField(
              controller: _name,
              onChanged: (_) => setState(() {}),
              textCapitalization: TextCapitalization.sentences,
              style: moFieldTextStyle(context),
              decoration: moFieldDecoration(context, hint: 'Operation'),
            ),
            const SizedBox(height: 16),
            const BomFieldLabel('Work Center', isRequired: true),
            BomLookupField(
              selectedId: _workcenterId,
              selectedLabel: _workcenterName,
              hint: 'Select work center',
              allowClear: false,
              search: (query) => widget.service.searchWorkcenters(
                query,
                companyId: widget.scope.companyId,
              ),
              onChanged: (choice) => setState(() {
                _workcenterId = choice?.id;
                _workcenterName = choice?.name ?? '';
              }),
            ),
            if (_showsVariants)
              _VariantsField(
                service: widget.service,
                templateId: widget.scope.templateId ?? 0,
                selected: _attributeValueIds,
                onChanged: (ids) => setState(() => _attributeValueIds = ids),
              ),
            if (_schema.hasCostMode && _schema.costModeOptions.isNotEmpty) ...[
              const SizedBox(height: 16),
              _optionField(
                'Cost based on',
                _schema.costModeOptions,
                _costMode,
                (value) => _costMode = value,
                key: const ValueKey('operationCostMode'),
              ),
            ],
            if (_showsBlockedBy) ...[
              const SizedBox(height: 16),
              const BomFieldLabel('Blocked By'),
              MoboMultiSelectField<int>(
                key: const ValueKey('operationBlockedBy'),
                hintText: 'Select operations',
                panelTitle: 'Blocked By',
                options: [
                  for (final option in _operationOptions(_otherOperations))
                    option,
                ],
                selected: _blockedBy,
                onChanged: (ids) => setState(() => _blockedBy = ids),
              ),
            ],
            if (_schema.hasTimeMode) ...[
              const SizedBox(height: 16),
              _optionField(
                'Duration Computation',
                _schema.timeModeOptions,
                _timeMode,
                (value) => _timeMode = value,
                key: const ValueKey('operationTimeMode'),
              ),
              if (_timeMode == 'auto') ...[
                const SizedBox(height: 16),
                const BomFieldLabel('Based on the Last Work Orders'),
                TextField(
                  key: const ValueKey('operationTimeBatch'),
                  controller: _timeBatch,
                  onChanged: (_) => setState(() {}),
                  keyboardType: TextInputType.number,
                  inputFormatters: wholeNumberInputFormatters,
                  style: moFieldTextStyle(context),
                  decoration: moFieldDecoration(context, hint: '10'),
                ),
              ],
            ],
            const SizedBox(height: 16),
            BomFieldLabel(
              _timeMode == 'auto' ? 'Default Duration' : 'Expected Duration',
              isRequired: true,
            ),
            TextField(
              key: const ValueKey('operationDuration'),
              controller: _duration,
              readOnly: true,
              onTap: _pickDuration,
              style: moFieldTextStyle(context),
              decoration: moFieldDecoration(context, hint: '00:00'),
            ),
            if (_schema.hasWorksheet &&
                _schema.worksheetTypeOptions.isNotEmpty) ...[
              const SizedBox(height: 16),
              _optionField(
                'Worksheet',
                _schema.worksheetTypeOptions,
                worksheetType,
                (value) {
                  _worksheetType = value;
                  _error = null;
                },
                key: const ValueKey('operationWorksheetType'),
              ),
              if (worksheetType == 'text') ...[
                const SizedBox(height: 16),
                const BomFieldLabel('Description'),
                TextField(
                  key: const ValueKey('operationNote'),
                  controller: _note,
                  onChanged: (_) => setState(() {}),
                  minLines: 3,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  style: moFieldTextStyle(context),
                  decoration: moFieldDecoration(
                    context,
                    hint: 'What to do in this operation',
                  ),
                ),
              ],
              if (worksheetType == 'google_slide') ...[
                const SizedBox(height: 16),
                const BomFieldLabel('Google Slide Link', isRequired: true),
                TextField(
                  key: const ValueKey('operationSlide'),
                  controller: _slide,
                  onChanged: (_) => setState(() => _error = null),
                  keyboardType: TextInputType.url,
                  style: moFieldTextStyle(context),
                  decoration: moFieldDecoration(
                    context,
                    hint: 'Google Slide link',
                  ),
                ),
              ],
              if (worksheetType == 'pdf') ...[
                const SizedBox(height: 16),
                const BomFieldLabel('PDF', isRequired: true),
                OutlinedButton.icon(
                  key: const ValueKey('operationPdf'),
                  onPressed: _pickPdf,
                  icon: const Icon(Icons.upload_file_outlined, size: 18),
                  label: Text(
                    _pdfName.isNotEmpty
                        ? _pdfName
                        : (widget.initial?.worksheetType == 'pdf'
                              ? 'Replace the PDF'
                              : 'Upload a PDF'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
            if (error != null) ...[
              const SizedBox(height: 12),
              MoInlineMessage(text: error),
            ],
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
