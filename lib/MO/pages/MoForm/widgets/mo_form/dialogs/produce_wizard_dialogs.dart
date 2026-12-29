import 'package:flutter/material.dart';

import '../../../../../../shared/models/odoo_wizard_action.dart';
import '../../../bloc/mo_form/mo_form_bloc.dart';
import '../../../bloc/mo_form/mo_form_event.dart';
import '../../../models/produce_outcome.dart';
import '../../../service/mo_production_service.dart';
import '../../../service/serial_wizard_service.dart';
import 'mo_dialog_kit.dart';
import 'serial_numbers_dialog.dart';
import '../../../../../../shared/widgets/mobo/mobo_loader.dart';
import '../../../../../../shared/widgets/mobo/mobo_theme.dart';

/// Opens the wizard Odoo returned while finishing an order and reports the
/// answer back to [bloc].
///
/// This is what the web client does when a button answers with a dialog instead
/// of finishing. Supported wizards:
/// • `mrp.production.backorder` — *Create a Backorder*
/// • `mrp.consumption.warning` — *Consumption Warning*
/// • the serial-numbers wizards of 17/18/19/20 — see [showSerialNumbersDialog]
///
/// Anything else is reported as an error rather than silently treated as done.
Future<void> showProduceWizard(
  BuildContext context, {
  required MoFormBloc bloc,
  required int moId,
  required OdooWizardAction action,
}) async {
  final service = bloc.productionService;
  ProduceOutcome? outcome;

  if (action.resModel == 'mrp.production.backorder') {
    outcome = await showDialog<ProduceOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BackorderDialog(action: action, service: service),
    );
  } else if (action.resModel == 'mrp.consumption.warning') {
    outcome = await showDialog<ProduceOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _ConsumptionWarningDialog(action: action, service: service),
    );
  } else if (SerialWizardKind.forModel(action.resModel) != null) {
    outcome = await showSerialNumbersDialog(context, action: action);
  } else {
    final title = action.name.isEmpty ? action.resModel : action.name;
    outcome = ProduceFailed(
      '"$title" needs more information that the app cannot collect yet. '
      'Please finish this step in Odoo.',
    );
  }

  // The page may have been left while the wizard was open.
  if (bloc.isClosed) return;
  bloc.add(
    outcome == null
        ? const DismissProduceWizard()
        : ProduceOutcomeReceived(moId, outcome),
  );
}

/// *Create a Backorder* — shown when fewer units were produced than ordered.
class _BackorderDialog extends StatefulWidget {
  final OdooWizardAction action;
  final MoProductionService service;

  const _BackorderDialog({required this.action, required this.service});

  @override
  State<_BackorderDialog> createState() => _BackorderDialogState();
}

class _BackorderDialogState extends State<_BackorderDialog> {
  bool _working = false;

  Future<void> _run(String method) async {
    setState(() => _working = true);
    final outcome = await widget.service.runWizard(widget.action, method);
    if (!mounted) return;
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // `barrierDismissible: false` does not stop the system back button. Leaving
    // mid-call would drop the answer of a call Odoo is still executing, so the
    // order would look unfinished although it was not.
    return PopScope(
      canPop: !_working,
      child: MoAlertDialog(
        title: 'Create a Backorder',
        onClose: _working ? null : () => Navigator.of(context).pop(),
        content: Text(
          'Create a backorder if you expect to process the remaining products '
          'later. Do not create a backorder if you will not process the '
          'remaining products.',
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            color: isDark ? Colors.white70 : Colors.black87,
          ),
        ),
        // Single row, like the rest of the app's dialogs — not the stacked
        // 3-button layout `MoDialogActions` falls back to for 2+ actions.
        // No separate "Discard": the system back button (still open via
        // `PopScope` above while idle) already dismisses this without
        // picking an option.
        actions: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _working ? null : () => _run('action_close_mo'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: MoDialogStyle.accent(isDark),
                  backgroundColor: Colors.transparent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  side: BorderSide(color: MoDialogStyle.accent(isDark)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  'No Backorder',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: MoDialogStyle.accent(isDark),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton(
                onPressed: _working ? null : () => _run('action_backorder'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: MoDialogStyle.accent(isDark),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: disabledButtonColors(
                    isDark,
                    busy: _working,
                  ).background,
                  disabledForegroundColor: MoboTheme.disabledButtonText,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: _working
                    ? SizedBox(
                        height: 18,
                        width: 18,
                        child: MoboLoader(color: Colors.white),
                      )
                    : const Text(
                        'Create Backorder',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One line of the consumption warning.
class _ConsumptionLine {
  final int? productId;
  final double expected;
  final double consumed;
  final String consumption;

  const _ConsumptionLine({
    required this.productId,
    required this.expected,
    required this.consumed,
    required this.consumption,
  });
}

/// *Consumption Warning* — a component was consumed in a different quantity
/// than the bill of materials expects.
class _ConsumptionWarningDialog extends StatefulWidget {
  final OdooWizardAction action;
  final MoProductionService service;

  const _ConsumptionWarningDialog({
    required this.action,
    required this.service,
  });

  @override
  State<_ConsumptionWarningDialog> createState() =>
      _ConsumptionWarningDialogState();
}

class _ConsumptionWarningDialogState extends State<_ConsumptionWarningDialog> {
  bool _working = false;
  Map<int, String> _names = const {};
  bool _isManager = false;

  late final List<_ConsumptionLine> _lines = _readLines();

  /// Strict mode blocks the confirmation; only a manager may force it.
  bool get _isStrict => _lines.any((line) => line.consumption == 'strict');

  @override
  void initState() {
    super.initState();
    _loadDetails();
  }

  /// The lines arrive as `default_mrp_consumption_warning_line_ids`, i.e. ORM
  /// create commands `[0, 0, {...}]`.
  List<_ConsumptionLine> _readLines() {
    final raw = widget.action.defaults['mrp_consumption_warning_line_ids'];
    if (raw is! List) return const [];

    final lines = <_ConsumptionLine>[];
    for (final command in raw) {
      if (command is! List || command.length < 3 || command[2] is! Map) {
        continue;
      }
      final vals = command[2] as Map;
      final product = vals['product_id'];
      lines.add(
        _ConsumptionLine(
          productId: product is int
              ? product
              : (product is List && product.isNotEmpty && product.first is int
                    ? product.first as int
                    : null),
          expected: _asDouble(vals['product_expected_qty_uom']),
          consumed: _asDouble(vals['product_consumed_qty_uom']),
          consumption: vals['consumption']?.toString() ?? 'warning',
        ),
      );
    }
    return lines;
  }

  Future<void> _loadDetails() async {
    final names = await widget.service.productNames(
      _lines.map((line) => line.productId).whereType<int>(),
    );
    final manager = _isStrict
        ? await widget.service.userHasGroup('mrp.group_mrp_manager')
        : false;
    if (!mounted) return;
    setState(() {
      _names = names;
      _isManager = manager;
    });
  }

  Future<void> _run(String method) async {
    setState(() => _working = true);
    final outcome = await widget.service.runWizard(widget.action, method);
    if (!mounted) return;
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white70 : Colors.black87;

    return PopScope(
      canPop: !_working,
      child: MoAlertDialog(
        title: 'Consumption Warning',
        onClose: _working ? null : () => Navigator.of(context).pop(),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'You consumed a different quantity than expected for the '
                'following products.',
                style: TextStyle(fontSize: 14, height: 1.4, color: textColor),
              ),
              const SizedBox(height: 6),
              Text(
                _isStrict
                    ? 'Please review your component consumption or ask a '
                          'manager to validate this manufacturing order.'
                    : 'Please confirm it has been done on purpose.',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  color: MoDialogStyle.text(isDark),
                ),
              ),
              const SizedBox(height: 12),
              for (final line in _lines) _lineRow(line, isDark),
            ],
          ),
        ),
        // A single row (not `MoDialogActions`' stacked layout) — "Discard"
        // moved to the close icon on the title instead of sitting below
        // these as a third action. Outlined/secondary on the left, filled/
        // primary on the right — same convention as every other dialog in
        // the app (Cancel|Add, No Backorder|Create Backorder, ...).
        //
        // No `crossAxisAlignment: CrossAxisAlignment.stretch` here: `
        // AlertDialog` measures its title/content/actions through an
        // internal `IntrinsicWidth` pass to size itself to fit, and `stretch`
        // needs the Row's own height up front to size its children — a
        // circular dependency under that intrinsic-width probe that crashed
        // with "RenderBox was not laid out" the moment this dialog opened.
        // Every other dialog's action Row in this app already omits it.
        // Both buttons get the same explicit height so they match even
        // though "Set Quantities & Validate" wraps to 2 lines and
        // "Confirm"/"Force" is 1 — a fixed `SizedBox` height, unlike
        // `CrossAxisAlignment.stretch`, doesn't need anything computed from
        // a sibling or from the Row's own size, so it can't trip up
        // `AlertDialog`'s `IntrinsicWidth` sizing pass.
        actions: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 52,
                child: OutlinedButton(
                  onPressed: _working ? null : () => _run('action_set_qty'),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: MoDialogStyle.accent(isDark)),
                    // Material's default ~24px-a-side button padding is what
                    // was squeezing this long label into overflowing its own
                    // button at half the dialog's width.
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    'Set Quantities & Validate',
                    textAlign: TextAlign.center,
                    // No `maxLines`/`softWrap: false` here on purpose —
                    // unlike the short "Cancel"/"Add" labels elsewhere,
                    // truncating this one would hide what the button
                    // actually does, so it wraps to a second line instead.
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: MoDialogStyle.accent(isDark),
                    ),
                  ),
                ),
              ),
            ),
            if (!_isStrict || _isManager) ...[
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _working ? null : () => _run('action_confirm'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: MoDialogStyle.accent(isDark),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: disabledButtonColors(
                        isDark,
                        busy: _working,
                      ).background,
                      disabledForegroundColor: MoboTheme.disabledButtonText,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: _working
                        ? SizedBox(
                            height: 18,
                            width: 18,
                            child: MoboLoader(color: Colors.white),
                          )
                        : Text(
                            _isStrict ? 'Force' : 'Confirm',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _lineRow(_ConsumptionLine line, bool isDark) {
    final name =
        _names[line.productId] ??
        (line.productId == null ? '-' : 'Product ${line.productId}');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xffEFF1F3),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              name,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: MoDialogStyle.text(isDark),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                'Expected ${_qty(line.expected)}',
                style: TextStyle(
                  fontSize: 12,
                  color: MoDialogStyle.label(isDark),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Consumed ${_qty(line.consumed)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: MoDialogStyle.text(isDark),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static double _asDouble(dynamic value) => value is num ? value.toDouble() : 0;

  static String _qty(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);
}
