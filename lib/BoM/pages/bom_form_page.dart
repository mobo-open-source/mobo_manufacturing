import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../Rating/review_service.dart';
import '../../core/navigation/data_loss_warning_dialog.dart';
import '../../shared/utils/odoo_error.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/mobo/mobo_checkbox.dart';
import '../../shared/widgets/mobo/mobo_form_field.dart';
import '../../shared/widgets/mobo/mobo_select_field.dart';
import '../../shared/widgets/mobo/mobo_submit_button.dart';
import '../../shared/widgets/pinned_action_bar.dart';
import '../../shared/widgets/snackbar.dart';
import '../model/bom_models.dart';
import '../service/bom_payload.dart';
import '../service/bom_schema.dart';
import '../service/bom_service.dart';
import '../widgets/bom_dialogs.dart';
import '../widgets/bom_fields.dart';
import '../widgets/bom_sections.dart';
import '../widgets/bom_shimmer.dart';
import '../widgets/bom_state_view.dart';
import '../../shared/widgets/safe_scaffold.dart';

/// What the form hands back when a bill of materials was saved.
class BomSaveResult {
  /// The saved record — the new one after a create.
  final int id;

  /// Whether the record was created (rather than edited).
  final bool created;

  const BomSaveResult({required this.id, required this.created});
}

/// Creates a bill of materials, or edits one when [bomId] is given.
///
/// The fields and their rules follow Odoo's own form, for every version from
/// 17 to 20 (see `BomSchema`):
/// - Product (required), variant, quantity and unit, reference, type, company
/// - Components, operations and by-products as editable lists
/// - Production settings: readiness, consumption (17-19), lead times,
///   operation type
///
/// Tabs and fields that Odoo hides behind a group (`mrp.group_mrp_routings`,
/// `mrp.group_mrp_byproducts`, `uom.group_uom`…) are hidden here too, unless
/// the record already has something in them.
///
/// Saving is blocked until the draft is valid *and* different from what was
/// loaded; leaving with unsaved changes asks first. Pops with a
/// [BomSaveResult] when saved.
class BomFormPage extends StatefulWidget {
  /// The record to edit; null creates a new one.
  final int? bomId;

  /// Replaces the default service in tests.
  final BomService? service;

  const BomFormPage({super.key, this.bomId, this.service});

  @override
  State<BomFormPage> createState() => _BomFormPageState();
}

enum _Phase { loading, ready, failed }

class _BomFormPageState extends State<BomFormPage> {
  late final BomService _service = widget.service ?? BomService();

  _Phase _phase = _Phase.loading;
  String _error = '';
  bool _saving = false;

  BomSchema? _schema;
  BomCapabilities _capabilities = const BomCapabilities();

  /// The record as loaded, for the diff on save. Null when creating.
  BomDetail? _original;

  BomDraft _draft = BomDraft();

  /// A copy of the draft as loaded, to tell whether anything changed.
  BomDraft _baseline = BomDraft();

  String _companyName = '';

  /// The units the finished product can be measured in.
  List<BomChoice> _unitChoices = const [];
  bool _loadingUnits = false;

  /// Finished products the search returned, so a pick brings its unit.
  final Map<int, BomProductOption> _knownProducts = {};

  final TextEditingController _code = TextEditingController();
  final TextEditingController _quantity = TextEditingController();
  final TextEditingController _leadTime = TextEditingController();
  final TextEditingController _daysToPrepare = TextEditingController();
  final TextEditingController _batchSize = TextEditingController();
  final TextEditingController _note = TextEditingController();

  bool get _isEdit => widget.bomId != null;

  bool get _isDirty => !_draft.sameAs(_baseline);

  Map<BomFormField, String> get _problems => BomPayload.validate(_draft);

  bool get _canSave => _isDirty && _problems.isEmpty && !_saving;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _code.dispose();
    _quantity.dispose();
    _leadTime.dispose();
    _daysToPrepare.dispose();
    _batchSize.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Loads what the form needs: the server's schema, what the user may do and,
  /// when editing, the record.
  Future<void> _init() async {
    setState(() => _phase = _Phase.loading);

    try {
      final schema = await _service.schema();
      final capabilities = await _service.capabilities();

      BomDraft draft;
      BomDetail? original;
      var companyName = '';

      final bomId = widget.bomId;
      if (bomId != null) {
        final loaded = await _service.loadDetail(bomId);
        if (loaded == null) {
          throw const BomException(
            'This bill of materials could not be found. It may have been '
            'deleted, or it belongs to a company that is not enabled.',
          );
        }
        original = loaded;
        draft = BomDraft.fromDetail(loaded);
        companyName = loaded.companyName;
      } else {
        final companyId = await _service.defaultCompanyId();
        draft = BomDraft(
          companyId: companyId,
          // What Odoo's field defaults to, shown so the choice is visible.
          consumption: schema.hasConsumption ? 'warning' : null,
        );
        if (capabilities.isMultiCompany && companyId != null) {
          final companies = await _service.searchCompanies('');
          for (final company in companies) {
            if (company.id == companyId) companyName = company.name;
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _schema = schema;
        _capabilities = capabilities;
        _original = original;
        _draft = draft;
        _baseline = draft.clone();
        _companyName = companyName;
        _code.text = draft.code;
        _quantity.text = formatQuantity(draft.quantity);
        _leadTime.text = '${draft.produceDelay}';
        _daysToPrepare.text = '${draft.daysToPrepare}';
        _batchSize.text = formatQuantity(draft.batchSize);
        _note.text = draft.note;
        _phase = _Phase.ready;
      });

      _loadUnitChoices();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.failed;
        _error = odooErrorMessage(
          error,
          fallback: 'Could not load the form. Please try again.',
        );
      });
    }
  }

  /// Loads the units the finished product may be measured in — what Odoo's
  /// own *Unit* dropdown offers for it.
  Future<void> _loadUnitChoices() async {
    final templateId = _draft.productTemplateId;
    if (templateId == null) return;

    setState(() => _loadingUnits = true);
    try {
      final units = await _service.uomChoices(templateId, isTemplate: true);
      if (!mounted || _draft.productTemplateId != templateId) return;
      setState(() {
        _unitChoices = units;
        _loadingUnits = false;
      });
    } catch (_) {
      // The unit stays the product's own; a failed list must not block saving.
      if (!mounted) return;
      setState(() => _loadingUnits = false);
    }
  }

  Future<List<BomChoice>> _searchProducts(String query) async {
    final found = await _service.searchProducts(
      query,
      companyId: _draft.companyId,
    );
    for (final product in found) {
      _knownProducts[product.id] = product;
    }
    return [for (final product in found) BomChoice(product.id, product.name)];
  }

  void _onProductPicked(BomChoice? choice) {
    final product = choice == null ? null : _knownProducts[choice.id];
    setState(() {
      _draft.productTemplateId = choice?.id;
      _draft.productName = choice?.name ?? '';
      // Odoo's onchange: a new product resets the variant and takes the
      // product's own unit.
      _draft.variantId = null;
      _draft.variantName = '';
      _draft.uomId = product?.uomId;
      _draft.uomName = product?.uomName ?? '';
      _unitChoices = const [];
    });
    _loadUnitChoices();
  }

  void _onTypeChanged(String type) => setState(() => _draft.type = type);

  void _onQuantityChanged(String text) =>
      setState(() => _draft.quantity = parseDecimal(text) ?? 0);

  /// What the row dialogs need of the form as it stands now.
  BomFormScope _scope(BomSchema schema) => BomFormScope(
    schema: schema,
    capabilities: _capabilities,
    companyId: _draft.companyId,
    templateId: _draft.productTemplateId,
    type: _draft.type,
    variantFree: _draft.variantId == null,
    operations: _draft.operations,
    allowDependencies: _draft.allowOperationDependencies,
  );

  Future<void> _addComponent() async {
    final schema = _schema;
    if (schema == null) return;
    final edit = await showBomComponentDialog(
      context,
      service: _service,
      scope: _scope(schema),
    );
    final component = edit?.value;
    if (component == null || !mounted) return;
    setState(() => _draft.components.add(component));
  }

  Future<void> _editComponent(int index) async {
    final schema = _schema;
    if (schema == null) return;
    final edit = await showBomComponentDialog(
      context,
      service: _service,
      scope: _scope(schema),
      initial: _draft.components[index],
    );
    if (edit == null || !mounted) return;
    setState(() {
      final component = edit.value;
      if (edit.deleted || component == null) {
        _draft.components.removeAt(index);
      } else {
        _draft.components[index] = component;
      }
    });
  }

  Future<void> _addByproduct() async {
    final schema = _schema;
    if (schema == null) return;
    final edit = await showBomByproductDialog(
      context,
      service: _service,
      scope: _scope(schema),
    );
    final byproduct = edit?.value;
    if (byproduct == null || !mounted) return;
    setState(() => _draft.byproducts.add(byproduct));
  }

  Future<void> _editByproduct(int index) async {
    final schema = _schema;
    if (schema == null) return;
    final edit = await showBomByproductDialog(
      context,
      service: _service,
      scope: _scope(schema),
      initial: _draft.byproducts[index],
    );
    if (edit == null || !mounted) return;
    setState(() {
      final byproduct = edit.value;
      if (edit.deleted || byproduct == null) {
        _draft.byproducts.removeAt(index);
      } else {
        _draft.byproducts[index] = byproduct;
      }
    });
  }

  Future<void> _addOperation() async {
    final schema = _schema;
    if (schema == null) return;
    final edit = await showBomOperationDialog(
      context,
      service: _service,
      scope: _scope(schema),
    );
    final operation = edit?.value;
    if (operation == null || !mounted) return;
    setState(() => _draft.operations.add(operation));
  }

  Future<void> _editOperation(int index) async {
    final schema = _schema;
    if (schema == null) return;
    final edit = await showBomOperationDialog(
      context,
      service: _service,
      scope: _scope(schema),
      initial: _draft.operations[index],
    );
    if (edit == null || !mounted) return;
    setState(() {
      final operation = edit.value;
      if (edit.deleted || operation == null) {
        // Also lets go of every row that pointed at it.
        _draft.removeOperationAt(index);
      } else {
        _draft.operations[index] = operation;
      }
    });
  }

  Future<void> _save() async {
    if (!_canSave) return;

    final problems = _problems;
    if (problems.isNotEmpty) {
      CustomSnackbar.showError(context, problems.values.first);
      return;
    }

    setState(() => _saving = true);
    try {
      final BomSaveResult result;
      final bomId = widget.bomId;
      final original = _original;
      if (bomId != null) {
        if (original == null) {
          throw const BomException(
            'The bill of materials has not finished loading yet.',
          );
        }
        await _service.update(bomId, original, _draft);
        result = BomSaveResult(id: bomId, created: false);
      } else {
        final id = await _service.create(_draft);
        result = BomSaveResult(id: id, created: true);
      }
      if (!mounted) return;

      ReviewService().trackSignificantEvent();
      // The form is done: what it held is saved, so leaving needs no warning.
      _baseline = _draft.clone();
      Navigator.of(context).pop(result);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      // The form stays as it was, so nothing typed is lost and it can be
      // saved again once the cause (a connection, a rule) is dealt with.
      CustomSnackbar.showError(
        context,
        odooErrorMessage(
          error,
          fallback: _isEdit
              ? 'Could not save the changes. Please try again.'
              : 'Could not create the bill of materials. Please try again.',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      canPop: !_isDirty && !_saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _saving) return;
        final discard = await DataLossWarningDialog.show(
          context: context,
          title: 'Discard Changes?',
          message: _isEdit
              ? 'You have unsaved changes. Do you want to discard them?'
              : 'This bill of materials has not been saved. Do you want to '
                    'discard it?',
          confirmText: 'Discard',
          cancelText: 'Keep Editing',
        );
        if (discard == true && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      // Everything else stays usable while saving: the button shows the
      // wait, and back is held off (canPop above) until Odoo has answered.
      child: AbsorbPointer(
        absorbing: _saving,
        child: SafeScaffold(
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          appBar: AppBar(
            elevation: 0,
            backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
            title: Text(
              _isEdit ? 'Edit Bill of Materials' : 'New Bill of Materials',
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF1A1A1A),
                fontWeight: FontWeight.w600,
              ),
            ),
            leading: IconButton(
              icon: Icon(
                HugeIcons.strokeRoundedArrowLeft01,
                color: isDark ? Colors.white : Colors.black,
                size: 28,
              ),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
          body: ConnectivityBanner(
            onReconnected: () {
              if (_phase == _Phase.failed) _init();
            },
            child: _body(isDark),
          ),
          bottomNavigationBar: _phase == _Phase.ready ? _saveBar(isDark) : null,
        ),
      ),
    );
  }

  Widget _body(bool isDark) {
    switch (_phase) {
      case _Phase.loading:
        return const BomFormShimmer();
      case _Phase.failed:
        return BomStateView.error(message: _error, onAction: _init);
      case _Phase.ready:
        final schema = _schema;
        if (schema == null) return const BomFormShimmer();
        return _form(isDark, schema);
    }
  }

  Widget _form(bool isDark, BomSchema schema) {
    final showOperations =
        bomShowsOperations(_draft.type) &&
        (_capabilities.hasRoutings || _draft.operations.isNotEmpty);
    final showByproducts =
        bomShowsByproducts(_draft.type) &&
        (_capabilities.hasByproducts || _draft.byproducts.isNotEmpty);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _generalCard(schema),
        if (_showsSettings(schema)) ...[
          const SizedBox(height: 16),
          _settingsCard(schema),
        ],
        const SizedBox(height: 8),
        BomTabsCard(
          tabs: [
            BomTab(
              label: 'Components',
              content: BomComponentsTab(
                components: _draft.components,
                onAdd: _addComponent,
                onEdit: _editComponent,
                problem: _problems[BomFormField.components],
              ),
            ),
            if (showOperations)
              BomTab(
                label: 'Operations',
                content: BomOperationsTab(
                  operations: _draft.operations,
                  onAdd: _addOperation,
                  onEdit: _editOperation,
                  problem: _problems[BomFormField.operations],
                ),
              ),
            if (showByproducts)
              BomTab(
                label: 'By-products',
                content: BomByproductsTab(
                  byproducts: _draft.byproducts,
                  onAdd: _addByproduct,
                  onEdit: _editByproduct,
                  problem: _problems[BomFormField.byproducts],
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  // ───────────────────────────── general ─────────────────────────────

  Widget _generalCard(BomSchema schema) {
    final quantityProblem = _quantity.text.trim().isEmpty
        ? null
        : _problems[BomFormField.quantity];

    // The types a form can create. A record of another type (subcontracting
    // needs a subcontractor, which this form does not take) keeps its own,
    // shown selected but not changeable to.
    final creatable = [
      for (final type in const ['normal', 'phantom'])
        if (schema.typeOptions.containsKey(type)) type,
    ];
    final types = [
      ...creatable,
      if (!creatable.contains(_draft.type)) _draft.type,
    ];

    // A local, so the checks below promote it (a field would not be).
    final templateId = _draft.productTemplateId;

    return BomSectionCard(
      title: 'General',
      dividedTitle: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BomFieldLabel('Product', isRequired: true),
          BomLookupField(
            key: const ValueKey('bomProduct'),
            selectedId: _draft.productTemplateId,
            selectedLabel: _draft.productName,
            hint: 'Select the product to make',
            allowClear: false,
            search: _searchProducts,
            onChanged: _onProductPicked,
          ),
          if (_capabilities.hasVariants && templateId != null) ...[
            const SizedBox(height: 16),
            const BomFieldLabel('Product Variant'),
            BomLookupField(
              key: ValueKey('bomVariant-$templateId'),
              selectedId: _draft.variantId,
              selectedLabel: _draft.variantName,
              hint: 'All variants',
              search: (query) async {
                final variants = await _service.searchVariants(
                  templateId,
                  query,
                );
                return [
                  for (final variant in variants)
                    BomChoice(variant.id, variant.name),
                ];
              },
              onChanged: (choice) => setState(() {
                _draft.variantId = choice?.id;
                _draft.variantName = choice?.name ?? '';
              }),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const BomFieldLabel('Quantity', isRequired: true),
                    MoboTextField(
                      key: const ValueKey('bomQuantity'),
                      controller: _quantity,
                      hintText: '1',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: _onQuantityChanged,
                    ),
                    if (quantityProblem != null) _InlineError(quantityProblem),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const BomFieldLabel('Unit'),
                    // As in Odoo, the unit sits beside the quantity and can be
                    // changed to any unit of the product's family. It waits
                    // for a product, whose own unit it starts as.
                    MoboSingleSelectField<int>(
                      key: const ValueKey('bomUnit'),
                      selected: _draft.uomId,
                      selectedLabel: _draft.uomName,
                      options: [
                        for (final unit in _unitChoices)
                          MoboSelectOption<int>(
                            value: unit.id,
                            label: unit.name,
                            detail: unit.detail,
                          ),
                      ],
                      allowClear: false,
                      enabled: templateId != null && _unitChoices.isNotEmpty,
                      hintText: templateId == null
                          ? 'Unit'
                          : (_loadingUnits ? 'Loading…' : 'Unit'),
                      panelTitle: 'Select unit',
                      // Every unit of the server can be offered: type to find one.
                      searchable: true,
                      onChanged: (id) {
                        final unit = _unitChoices
                            .where((unit) => unit.id == id)
                            .firstOrNull;
                        if (unit == null) return;
                        setState(() {
                          _draft.uomId = unit.id;
                          _draft.uomName = unit.name;
                        });
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const BomFieldLabel('Reference'),
          MoboTextField(
            key: const ValueKey('bomCode'),
            controller: _code,
            hintText: 'Internal reference',
            onChanged: (text) => setState(() => _draft.code = text),
          ),
          const SizedBox(height: 16),
          const BomFieldLabel('Type', isRequired: true),
          // The label on the left and the checkbox on the right, as in the
          // app's other forms. One type is always chosen, so ticking another
          // moves the tick and the ticked one cannot be cleared.
          _TypeChoices(
            types: [for (final type in types) (type, schema.typeLabel(type))],
            selected: _draft.type,
            creatable: creatable,
            onSelected: _onTypeChanged,
          ),
          if (_draft.isKit) ...[
            const SizedBox(height: 8),
            const _Hint(
              'A kit is not produced with a manufacturing order. It is '
              'exploded into its components when it is added to one, or moved '
              'in a transfer.',
            ),
          ],
          if (_capabilities.isMultiCompany) ...[
            const SizedBox(height: 16),
            const BomFieldLabel('Company'),
            BomLookupField(
              key: const ValueKey('bomCompany'),
              selectedId: _draft.companyId,
              selectedLabel: _companyName,
              hint: 'Visible to all',
              search: _service.searchCompanies,
              onChanged: (choice) => setState(() {
                _draft.companyId = choice?.id;
                _companyName = choice?.name ?? '';
              }),
            ),
          ],
        ],
      ),
    );
  }

  // ─────────────────────────── settings ───────────────────────────

  /// Whether the "Custom Operation Dependencies" switch is offered: the server
  /// has it, and so does an operations tab to depend on.
  bool _showsDependencies(BomSchema schema) =>
      schema.hasOperationDependencies &&
      bomShowsOperations(_draft.type) &&
      (_capabilities.hasRoutings || _draft.operations.isNotEmpty);

  /// Whether the Miscellaneous card has anything to show for this BoM — a kit
  /// has only the dependencies and the notes.
  bool _showsSettings(BomSchema schema) =>
      bomShowsProduction(_draft.type) ||
      _showsDependencies(schema) ||
      schema.hasNote;

  Widget _settingsCard(BomSchema schema) {
    final consumption = schema.consumptionOptions;
    final production = bomShowsProduction(_draft.type);
    final batchProblem = _problems[BomFormField.batchSize];

    return BomSectionCard(
      title: 'Miscellaneous',
      dividedTitle: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (production && _capabilities.hasRoutings) ...[
            const BomFieldLabel('Manufacturing Readiness'),
            MoboSingleSelectField<String>(
              selected: _draft.readiness,
              options: [
                for (final entry in schema.readinessOptions.entries)
                  MoboSelectOption<String>(
                    value: entry.key,
                    label: entry.value,
                  ),
              ],
              allowClear: false,
              panelTitle: 'Manufacturing Readiness',
              onChanged: (value) {
                if (value != null) setState(() => _draft.readiness = value);
              },
            ),
            const SizedBox(height: 16),
          ],
          // Odoo 20 removed the setting, so the field only exists on 17-19.
          if (production && consumption.isNotEmpty) ...[
            const BomFieldLabel('Flexible Consumption'),
            MoboSingleSelectField<String>(
              selected: _draft.consumption,
              options: [
                for (final entry in consumption.entries)
                  MoboSelectOption<String>(
                    value: entry.key,
                    label: entry.value,
                  ),
              ],
              allowClear: false,
              panelTitle: 'Flexible Consumption',
              onChanged: (value) {
                if (value != null) setState(() => _draft.consumption = value);
              },
            ),
            const SizedBox(height: 16),
          ],
          if (production) ...[
            const BomFieldLabel('Manufacturing Lead Time (days)'),
            MoboTextField(
              key: const ValueKey('bomLeadTime'),
              controller: _leadTime,
              hintText: '0',
              keyboardType: TextInputType.number,
              onChanged: (text) =>
                  setState(() => _draft.produceDelay = int.tryParse(text) ?? 0),
            ),
            const SizedBox(height: 16),
            const BomFieldLabel('Days to Prepare Manufacturing Order'),
            MoboTextField(
              key: const ValueKey('bomDaysToPrepare'),
              controller: _daysToPrepare,
              hintText: '0',
              keyboardType: TextInputType.number,
              onChanged: (text) => setState(
                () => _draft.daysToPrepare = int.tryParse(text) ?? 0,
              ),
            ),
          ],
          if (production && _capabilities.hasOperationTypes) ...[
            const SizedBox(height: 16),
            const BomFieldLabel('Operation Type'),
            BomLookupField(
              key: const ValueKey('bomPickingType'),
              selectedId: _draft.pickingTypeId,
              selectedLabel: _draft.pickingTypeName,
              hint: 'Any operation type',
              search: (query) => _service.searchOperationTypes(
                query,
                companyId: _draft.companyId,
              ),
              onChanged: (choice) => setState(() {
                _draft.pickingTypeId = choice?.id;
                _draft.pickingTypeName = choice?.name ?? '';
              }),
            ),
          ],
          // Odoo 19 and later: manufacturing orders made on their own can be
          // cut into batches of a fixed size.
          if (schema.hasBatchSize && bomShowsBatch(_draft.type)) ...[
            const SizedBox(height: 8),
            MoboCheckboxTile(
              key: const ValueKey('bomEnableBatchSize'),
              title: 'Batch Size',
              value: _draft.enableBatchSize,
              checkboxAtEnd: true,
              onChanged: (value) =>
                  setState(() => _draft.enableBatchSize = value),
            ),
            if (_draft.enableBatchSize) ...[
              const SizedBox(height: 8),
              const BomFieldLabel('Batch Size Value'),
              MoboTextField(
                key: const ValueKey('bomBatchSize'),
                controller: _batchSize,
                hintText: '1',
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (text) =>
                    setState(() => _draft.batchSize = parseDecimal(text) ?? 0),
              ),
              if (batchProblem != null) _InlineError(batchProblem),
            ],
          ],
          if (_showsDependencies(schema)) ...[
            const SizedBox(height: 8),
            MoboCheckboxTile(
              key: const ValueKey('bomOperationDependencies'),
              title: 'Custom Operation Dependencies',
              value: _draft.allowOperationDependencies,
              checkboxAtEnd: true,
              onChanged: (value) =>
                  setState(() => _draft.allowOperationDependencies = value),
            ),
          ],
          if (schema.hasContinuous &&
              bomShowsBatch(_draft.type) &&
              _capabilities.hasRoutings) ...[
            const SizedBox(height: 8),
            MoboCheckboxTile(
              key: const ValueKey('bomContinuous'),
              title: 'Continuous Production',
              value: _draft.continuous,
              checkboxAtEnd: true,
              onChanged: (value) => setState(() => _draft.continuous = value),
            ),
          ],
          if (schema.hasNote) ...[
            const SizedBox(height: 16),
            const BomFieldLabel('Additional Notes'),
            MoboTextField(
              key: const ValueKey('bomNote'),
              controller: _note,
              hintText: 'Notes for the manufacturing orders',
              minLines: 3,
              maxLines: 6,
              onChanged: (text) => setState(() => _draft.note = text),
            ),
          ],
        ],
      ),
    );
  }

  /// The bottom Save button — enabled once the draft is valid and has changed.
  /// mobo CRM's pinned Save bar. The save runs in the button — the wave and
  /// "Saving..." / "Creating..." — not in a dialog over the form.
  Widget _saveBar(bool isDark) {
    return PinnedActionBar(
      child: MoboSubmitButton(
        key: const ValueKey('saveBom'),
        label: _isEdit ? 'Save Changes' : 'Create Bill of Materials',
        loadingLabel: _isEdit ? 'Saving...' : 'Creating...',
        icon: HugeIcons.strokeRoundedFloppyDisk,
        isLoading: _saving,
        isReady: _canSave,
        onPressed: _canSave ? _save : null,
      ),
    );
  }
}

/// The BoM types as rows: the label on the left, a checkbox on the right.
class _TypeChoices extends StatelessWidget {
  /// `(value, label)` of every type shown.
  final List<(String, String)> types;
  final String selected;

  /// The values that can be chosen; another one is shown but fixed.
  final List<String> creatable;
  final ValueChanged<String> onSelected;

  const _TypeChoices({
    required this.types,
    required this.selected,
    required this.creatable,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    // No fill, no side padding and no divider: the rows sit on the card
    // itself, their labels lined up with the other fields' labels.
    return Column(
      children: [
        for (final type in types)
          MoboCheckboxTile(
            key: ValueKey('bomType-${type.$1}'),
            title: type.$2,
            value: selected == type.$1,
            checkboxAtEnd: true,
            onChanged: creatable.contains(type.$1)
                ? (ticked) {
                    if (ticked) onSelected(type.$1);
                  }
                : null,
          ),
      ],
    );
  }
}

class _InlineError extends StatelessWidget {
  final String text;

  const _InlineError(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        style: const TextStyle(color: Colors.red, fontSize: 12, height: 1.3),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  final String text;

  const _Hint(this.text);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          height: 1.35,
          color: isDark ? Colors.white54 : Colors.black45,
        ),
      ),
    );
  }
}
