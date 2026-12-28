import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../BoM/model/bom_models.dart';
import '../../BoM/widgets/bom_dialogs.dart' show BomRowEdit;
import '../../BoM/widgets/bom_fields.dart';
import '../../BoM/widgets/bom_shimmer.dart';
import '../../BoM/widgets/bom_state_view.dart';
import '../../Rating/review_service.dart';
import '../../core/navigation/data_loss_warning_dialog.dart';
import '../../globals.dart';
import '../../shared/utils/odoo_error.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/mobo/mobo_form_field.dart';
import '../../shared/widgets/mobo/mobo_select_field.dart';
import '../../shared/widgets/saving_overlay.dart';
import '../../shared/widgets/snackbar.dart';
import '../model/work_center_models.dart';
import '../service/work_center_payload.dart';
import '../service/work_center_schema.dart';
import '../service/work_center_service.dart';
import '../widgets/work_center_capacity_table.dart';
import '../widgets/work_center_dialogs.dart';
import '../widgets/work_center_time_field.dart';
import '../../shared/widgets/safe_scaffold.dart';
import '../../shared/widgets/mobo/mobo_loader.dart';
import '../../shared/widgets/mobo/mobo_theme.dart';

/// What the form hands back when a work center was saved.
class WorkCenterSaveResult {
  /// The saved record — the new one after a create.
  final int id;

  /// Whether the record was created (rather than edited).
  final bool created;

  const WorkCenterSaveResult({required this.id, required this.created});
}

/// Creates a work center, or edits one when [workCenterId] is given.
///
/// The fields and their rules follow Odoo's own form on every version from 17
/// to 20 (see `WorkCenterSchema`): name and working hours are required, the
/// time efficiency must be above zero, the capacity (Odoo 17 and 18) strictly
/// positive, and product capacities may leave out the product from Odoo 19.
///
/// Saving is blocked until the draft is valid *and* different from what was
/// loaded; leaving with unsaved changes asks first. Pops with a
/// [WorkCenterSaveResult] when saved.
class WorkCenterFormPage extends StatefulWidget {
  /// The record to edit; null creates a new one.
  final int? workCenterId;

  /// Replaces the default service in tests.
  final WorkCenterService? service;

  const WorkCenterFormPage({super.key, this.workCenterId, this.service});

  @override
  State<WorkCenterFormPage> createState() => _WorkCenterFormPageState();
}

enum _Phase { loading, ready, failed }

class _WorkCenterFormPageState extends State<WorkCenterFormPage> {
  late final WorkCenterService _service = widget.service ?? WorkCenterService();

  _Phase _phase = _Phase.loading;
  String _error = '';
  bool _saving = false;

  WorkCenterSchema? _schema;
  WorkCenterCapabilities _capabilities = const WorkCenterCapabilities();

  /// The record as loaded, for the diff on save. Null when creating.
  WorkCenterDetail? _original;

  WorkCenterDraft _draft = WorkCenterDraft();

  /// A copy of the draft as loaded, to tell whether anything changed.
  WorkCenterDraft _baseline = WorkCenterDraft();

  /// What the two many2many pickers offer.
  List<WorkCenterTag> _tagOptions = const [];
  List<BomChoice> _alternativeOptions = const [];

  final TextEditingController _name = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _barcode = TextEditingController();
  final TextEditingController _efficiency = TextEditingController();
  final TextEditingController _capacity = TextEditingController();
  final TextEditingController _oeeTarget = TextEditingController();
  final TextEditingController _setup = TextEditingController();
  final TextEditingController _cleanup = TextEditingController();
  final TextEditingController _cost = TextEditingController();
  final TextEditingController _note = TextEditingController();

  bool get _isEdit => widget.workCenterId != null;

  bool get _isDirty => !_draft.sameAs(_baseline);

  Map<WorkCenterFormField, String> get _problems {
    final schema = _schema;
    if (schema == null) return const {};
    return WorkCenterPayload.validate(
      _draft,
      schema,
      selfId: widget.workCenterId,
    );
  }

  bool get _canSave => _isDirty && _problems.isEmpty && !_saving;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _code,
      _barcode,
      _efficiency,
      _capacity,
      _oeeTarget,
      _setup,
      _cleanup,
      _cost,
      _note,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Loads what the form needs: the server's schema, what the user may do and,
  /// when editing, the record.
  Future<void> _init() async {
    setState(() => _phase = _Phase.loading);

    try {
      final schema = await _service.schema();
      final capabilities = await _service.capabilities();

      WorkCenterDraft draft;
      WorkCenterDetail? original;

      final id = widget.workCenterId;
      if (id != null) {
        final loaded = await _service.loadDetail(id);
        if (loaded == null) {
          throw const WorkCenterException(
            'This work center could not be found. It may have been deleted, '
            'or it belongs to a company that is not enabled.',
          );
        }
        original = loaded;
        draft = WorkCenterDraft.fromDetail(loaded);
      } else {
        draft = await _service.newDraft();
        if (capabilities.isMultiCompany && draft.companyId != null) {
          final companies = await _service.searchCompanies('');
          for (final company in companies) {
            if (company.id == draft.companyId) draft.companyName = company.name;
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
        _name.text = draft.name;
        _code.text = draft.code;
        _barcode.text = draft.barcode;
        _efficiency.text = formatQuantity(draft.timeEfficiency);
        _capacity.text = formatQuantity(draft.defaultCapacity);
        _oeeTarget.text = formatQuantity(draft.oeeTarget);
        _setup.text = formatQuantity(draft.timeStart);
        _cleanup.text = formatQuantity(draft.timeStop);
        _cost.text = formatQuantity(draft.costsHour);
        _note.text = draft.note;
        _phase = _Phase.ready;
      });

      _loadOptions();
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

  /// The tags and work centers the two pickers list. Best effort: a failed list
  /// leaves the picker with what the record already has.
  Future<void> _loadOptions() async {
    try {
      final tags = await _service.allTags();
      if (mounted) setState(() => _tagOptions = tags);
    } catch (_) {
      // The picker shows the tags the record already has.
    }
    try {
      final alternatives = await _service.alternativeChoices(
        companyId: _draft.companyId,
        excludeId: widget.workCenterId,
      );
      if (mounted) setState(() => _alternativeOptions = alternatives);
    } catch (_) {
      // Same for the alternatives.
    }
  }

  void _onNumber(TextEditingController controller, void Function(double) set) {
    setState(() => set(parseDecimal(controller.text) ?? 0));
  }

  Future<void> _addCapacity() async {
    final schema = _schema;
    if (schema == null) return;
    final edit = await showWorkCenterCapacityDialog(
      context,
      service: _service,
      companyId: _draft.companyId,
      productRequired: schema.capacityProductRequired,
    );
    final row = edit?.value;
    if (row == null || !mounted) return;
    setState(() => _draft.capacities.add(row));
  }

  Future<void> _editCapacity(int index) async {
    final schema = _schema;
    if (schema == null) return;
    final BomRowEdit<WorkCenterCapacity>? edit =
        await showWorkCenterCapacityDialog(
          context,
          service: _service,
          companyId: _draft.companyId,
          productRequired: schema.capacityProductRequired,
          initial: _draft.capacities[index],
        );
    if (edit == null || !mounted) return;
    setState(() {
      final row = edit.value;
      if (edit.deleted || row == null) {
        _draft.capacities.removeAt(index);
      } else {
        _draft.capacities[index] = row;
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
      final WorkCenterSaveResult result;
      final id = widget.workCenterId;
      final original = _original;
      if (id != null) {
        if (original == null) {
          throw const WorkCenterException(
            'The work center has not finished loading yet.',
          );
        }
        await _service.update(id, original, _draft);
        result = WorkCenterSaveResult(id: id, created: false);
      } else {
        final created = await _service.create(_draft);
        result = WorkCenterSaveResult(id: created, created: true);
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
              : 'Could not create the work center. Please try again.',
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
              : 'This work center has not been saved. Do you want to discard '
                    'it?',
          confirmText: 'Discard',
          cancelText: 'Keep Editing',
        );
        if (discard == true && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: SavingOverlay(
        isSaving: _saving,
        message: _isEdit ? 'Saving Changes' : 'Creating Work Center',
        child: SafeScaffold(
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          appBar: AppBar(
            elevation: 0,
            backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
            title: Text(
              _isEdit ? 'Edit Work Center' : 'New Work Center',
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

  Widget _form(bool isDark, WorkCenterSchema schema) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _generalCard(schema),
        const SizedBox(height: 16),
        _productionCard(schema),
        const SizedBox(height: 16),
        BomSectionCard(
          title: 'Costing Information',
          dividedTitle: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const BomFieldLabel('Cost per Hour'),
              _numberField(
                key: 'workCenterCost',
                controller: _cost,
                onChanged: (v) => _draft.costsHour = v,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        BomSectionCard(
          title: 'Description',
          dividedTitle: true,
          child: MoboTextField(
            key: const ValueKey('workCenterNote'),
            controller: _note,
            hintText: 'Description of the work center...',
            minLines: 3,
            maxLines: 8,
            keyboardType: TextInputType.multiline,
            onChanged: (text) => setState(() => _draft.note = text),
          ),
        ),
        if (schema.hasCapacities) ...[
          const SizedBox(height: 16),
          _capacitiesCard(),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _numberField({
    required String key,
    required TextEditingController controller,
    required void Function(double) onChanged,
    String? problem,
    String hint = '0',
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MoboTextField(
          key: ValueKey(key),
          controller: controller,
          hintText: hint,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => _onNumber(controller, onChanged),
        ),
        if (problem != null && controller.text.trim().isNotEmpty)
          _InlineError(problem),
      ],
    );
  }

  // ───────────────────────────── general ─────────────────────────────

  /// [options] plus anything already [selected] that the list did not hold, so
  /// a chip never loses its label.
  List<MoboSelectOption<int>> _options(
    Iterable<(int, String)> options,
    Iterable<(int, String)> selected,
  ) {
    final seen = <int>{};
    return [
      for (final (id, name) in [...options, ...selected])
        if (seen.add(id)) MoboSelectOption<int>(value: id, label: name),
    ];
  }

  Widget _generalCard(WorkCenterSchema schema) {
    final problems = _problems;

    return BomSectionCard(
      title: 'General',
      dividedTitle: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BomFieldLabel('Work Center Name', isRequired: true),
          MoboTextField(
            key: const ValueKey('workCenterName'),
            controller: _name,
            hintText: 'Work center name',
            onChanged: (text) => setState(() => _draft.name = text),
          ),
          if (problems[WorkCenterFormField.name] case final problem?
              when _name.text.trim().isNotEmpty)
            _InlineError(problem),
          const SizedBox(height: 16),
          const BomFieldLabel('Tags'),
          MoboMultiSelectField<int>(
            key: const ValueKey('workCenterTags'),
            hintText: 'Select tags',
            options: _options(
              [for (final tag in _tagOptions) (tag.id, tag.name)],
              [for (final tag in _draft.tags) (tag.id, tag.name)],
            ),
            selected: [for (final tag in _draft.tags) tag.id],
            onChanged: (ids) => setState(() {
              final known = {
                for (final tag in [..._tagOptions, ..._draft.tags]) tag.id: tag,
              };
              _draft.tags = [
                for (final id in ids)
                  if (known[id] case final tag?) tag,
              ];
            }),
          ),
          const SizedBox(height: 16),
          const BomFieldLabel('Alternative Work Centers'),
          MoboMultiSelectField<int>(
            key: const ValueKey('workCenterAlternatives'),
            hintText: 'Select work centers',
            options: _options(
              [for (final other in _alternativeOptions) (other.id, other.name)],
              [for (final other in _draft.alternatives) (other.id, other.name)],
            ),
            selected: [for (final other in _draft.alternatives) other.id],
            onChanged: (ids) => setState(() {
              final known = {
                for (final other in [
                  ..._alternativeOptions,
                  ..._draft.alternatives,
                ])
                  other.id: other,
              };
              _draft.alternatives = [
                for (final id in ids)
                  if (known[id] case final other?) other,
              ];
            }),
          ),
          const SizedBox(height: 16),
          const BomFieldLabel('Code'),
          MoboTextField(
            key: const ValueKey('workCenterCode'),
            controller: _code,
            hintText: 'Code',
            onChanged: (text) => setState(() => _draft.code = text),
          ),
          if (schema.hasBarcode) ...[
            const SizedBox(height: 16),
            const BomFieldLabel('Barcode'),
            MoboTextField(
              key: const ValueKey('workCenterBarcode'),
              controller: _barcode,
              hintText: 'Scan to select the work center in shopfloor',
              onChanged: (text) => setState(() => _draft.barcode = text),
            ),
          ],
          const SizedBox(height: 16),
          const BomFieldLabel('Working Hours', isRequired: true),
          BomLookupField(
            key: const ValueKey('workCenterCalendar'),
            selectedId: _draft.calendarId,
            selectedLabel: _draft.calendarName,
            hint: 'Select working hours',
            allowClear: false,
            search: (query) =>
                _service.searchCalendars(query, companyId: _draft.companyId),
            onChanged: (choice) => setState(() {
              _draft.calendarId = choice?.id;
              _draft.calendarName = choice?.name ?? '';
            }),
          ),
          if (_capabilities.isMultiCompany) ...[
            const SizedBox(height: 16),
            const BomFieldLabel('Company'),
            BomLookupField(
              key: const ValueKey('workCenterCompany'),
              selectedId: _draft.companyId,
              selectedLabel: _draft.companyName,
              hint: 'Visible to all',
              search: _service.searchCompanies,
              onChanged: (choice) => setState(() {
                _draft.companyId = choice?.id;
                _draft.companyName = choice?.name ?? '';
              }),
            ),
          ],
        ],
      ),
    );
  }

  // ─────────────────────────── production ───────────────────────────

  Widget _productionCard(WorkCenterSchema schema) {
    final problems = _problems;

    return BomSectionCard(
      title: 'Production Information',
      dividedTitle: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const BomFieldLabel('Time Efficiency (%)', isRequired: true),
          _numberField(
            key: 'workCenterEfficiency',
            controller: _efficiency,
            hint: '100',
            problem: problems[WorkCenterFormField.timeEfficiency],
            onChanged: (v) => _draft.timeEfficiency = v,
          ),
          if (schema.hasDefaultCapacity) ...[
            const SizedBox(height: 16),
            const BomFieldLabel('Capacity', isRequired: true),
            _numberField(
              key: 'workCenterCapacity',
              controller: _capacity,
              hint: '1',
              problem: problems[WorkCenterFormField.defaultCapacity],
              onChanged: (v) => _draft.defaultCapacity = v,
            ),
          ],
          const SizedBox(height: 16),
          const BomFieldLabel('OEE Target (%)'),
          _numberField(
            key: 'workCenterOeeTarget',
            controller: _oeeTarget,
            hint: '90',
            problem: problems[WorkCenterFormField.oeeTarget],
            onChanged: (v) => _draft.oeeTarget = v,
          ),
          const SizedBox(height: 16),
          const BomFieldLabel('Time before Production'),
          WorkCenterTimeField(
            key: const ValueKey('workCenterSetup'),
            controller: _setup,
            onPicked: (v) => setState(() => _draft.timeStart = v),
          ),
          const SizedBox(height: 16),
          const BomFieldLabel('Time after Production'),
          WorkCenterTimeField(
            key: const ValueKey('workCenterCleanup'),
            controller: _cleanup,
            onPicked: (v) => setState(() => _draft.timeStop = v),
          ),
        ],
      ),
    );
  }

  Widget _capacitiesCard() {
    return WorkCenterCapacityTable(
      capacities: _draft.capacities,
      onAdd: _addCapacity,
      onEdit: _editCapacity,
      problem: _problems[WorkCenterFormField.capacities],
    );
  }

  /// The bottom Save button — enabled once the draft is valid and has changed.
  Widget _saveBar(bool isDark) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            key: const ValueKey('saveWorkCenter'),
            onPressed: _canSave ? _save : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppStyle.primaryColor,
              foregroundColor: Colors.white,
              disabledBackgroundColor: disabledButtonColors(
                isDark,
                busy: _saving,
              ).background,
              disabledForegroundColor: MoboTheme.disabledButtonText,
              minimumSize: const Size.fromHeight(48),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              elevation: 0,
              shadowColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            // While the write runs the wave plays in the button, which stays
            // Mobo-coloured: grey only means "nothing to save yet".
            child: _saving
                ? ButtonLoading(
                    label: _isEdit ? 'Saving...' : 'Creating...',
                    fontSize: 16,
                    loaderSize: 24,
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.save_rounded, size: 20),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _isEdit ? 'Save Changes' : 'Create Work Center',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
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
