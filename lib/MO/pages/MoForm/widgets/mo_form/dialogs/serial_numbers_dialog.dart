import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../../../shared/models/odoo_wizard_action.dart';
import '../../../../../../shared/services/lot_service.dart';
import '../../../../../../shared/utils/odoo_error.dart';
import '../../../models/produce_outcome.dart';
import '../../../service/serial_wizard_service.dart';
import 'mo_dialog_kit.dart';
import '../../../../../../shared/widgets/mobo/mobo_loader.dart';
import '../../../../../../shared/widgets/mobo/mobo_theme.dart';

/// Opens Odoo's serial-numbers wizard for [action] and resolves with how it
/// ended: [ProduceDone] / [ProduceWizard] once applied, or null when the user
/// cancelled it.
///
/// One dialog covers all three generations of the wizard (17 *Serial Mass
/// Produce*, 18 *Mass Produce*, 19 *Serial Numbers*): they share the same four
/// controls — *First SN*, *Number of SN*, *Generate*, and the one-per-line list
/// — and differ only in the buttons at the bottom, which
/// [SerialWizardSession] decides.
Future<ProduceOutcome?> showSerialNumbersDialog(
  BuildContext context, {
  required OdooWizardAction action,
  SerialWizardService? service,
}) {
  return showDialog<ProduceOutcome>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SerialNumbersDialog(
      action: action,
      service: service ?? SerialWizardService(),
    ),
  );
}

class _SerialNumbersDialog extends StatefulWidget {
  final OdooWizardAction action;
  final SerialWizardService service;

  const _SerialNumbersDialog({required this.action, required this.service});

  @override
  State<_SerialNumbersDialog> createState() => _SerialNumbersDialogState();
}

class _SerialNumbersDialogState extends State<_SerialNumbersDialog> {
  final _first = TextEditingController();
  final _count = TextEditingController();
  final _serials = TextEditingController();

  SerialWizardSession? _session;
  String? _loadError;
  String? _error;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _first.dispose();
    _count.dispose();
    _serials.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() => _loadError = null);
    try {
      final session = await widget.service.open(widget.action);
      if (!mounted) return;
      setState(() {
        _session = session;
        _first.text = session.firstSerial;
        final suggested = session.count > 0
            ? session.count
            : session.expectedQty.floor();
        _count.text = suggested > 0 ? '$suggested' : '';
        _serials.text = session.initialSerials.join('\n');
      });
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _loadError = odooErrorMessage(
          e,
          fallback: 'Could not open the serial numbers window.',
        ),
      );
    }
  }

  List<String> get _list => LotService.parseSerialNumbers(_serials.text);

  /// *Generate* — one run of consecutive numbers from *First SN*.
  void _generate() {
    final session = _session!;
    final first = _first.text.trim();
    final count = int.tryParse(_count.text.trim()) ?? 0;

    // The same two refusals Odoo raises for this button.
    if (first.isEmpty) {
      setState(
        () => _error =
            'Please specify the first serial number you would like to use.',
      );
      return;
    }
    if (count < 1) {
      setState(
        () => _error =
            'The number of Serial Numbers to generate must be greater than zero.',
      );
      return;
    }

    // Odoo generates first and complains afterwards (and a mistyped extra zero
    // would freeze the phone building millions of names), so refuse up front
    // what could never be applied.
    final current = _list;
    final total =
        (session.kind == SerialWizardKind.assignSerial ? current.length : 0) +
        count;
    if (total > session.expectedQty) {
      setState(() => _error = SerialWizardSession.tooManyMessage);
      return;
    }

    final names = session.generate(
      first: first,
      count: count,
      current: current,
    );
    setState(() {
      _error = null;
      _serials.text = names.join('\n');
    });
  }

  Future<void> _apply(SerialApplyOption option) async {
    final session = _session!;
    final serials = _list;
    setState(() {
      _working = true;
      _error = null;
    });

    if (session.rejectsExisting) {
      try {
        final existing = await widget.service.existingSerials(session, serials);
        if (existing.isNotEmpty) {
          if (!mounted) return;
          setState(() {
            _working = false;
            _error = 'Existing Serial Numbers (${existing.join(',')})';
          });
          return;
        }
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _working = false;
          _error = odooErrorMessage(
            e,
            fallback: 'Could not check the serial numbers.',
          );
        });
        return;
      }
    }

    final outcome = await widget.service.apply(
      session,
      option,
      serials,
      first: _first.text,
      count: int.tryParse(_count.text.trim()) ?? serials.length,
    );
    if (!mounted) return;

    if (outcome is ProduceFailed) {
      setState(() {
        _working = false;
        _error = outcome.message;
      });
      return;
    }
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final session = _session;

    final serials = session == null ? const <String>[] : _list;
    final options = session != null && session.validate(serials) == null
        ? session.optionsFor(serials.length)
        : const <SerialApplyOption>[];

    // The dialog cannot be tapped away, but the system back button can still
    // pop it. While Odoo is applying the numbers that would drop the answer of
    // a call that is still running, so back is ignored until it returns.
    return PopScope(
      canPop: !_working,
      child: MoAlertDialog(
        title: session?.title ?? 'Serial Numbers',
        subtitle: session == null
            ? null
            : [
                session.productionName,
                session.productName,
              ].where((part) => part.isNotEmpty).join(' · '),
        onClose: _working ? null : () => Navigator.of(context).pop(),
        content: _loadError != null
            ? _loadFailure(isDark)
            : session == null
            ? const SizedBox(height: 140, child: Center(child: MoboLoader()))
            : _form(isDark, session, serials, options),
        actions: _buildActions(options, isDark),
      ),
    );
  }

  /// A single row — the primary option (`option.primary`, Odoo's default)
  /// filled, any other option outlined next to it — instead of a stacked
  /// ALL-CAPS column with a separate quiet "Cancel" below. Cancel moved to
  /// the title's close icon (see `onClose` above): the dialog is already
  /// not tappable-away, so the only other way to back out was the system
  /// back button, which this leaves untouched.
  Widget _buildActions(List<SerialApplyOption> options, bool isDark) {
    if (options.isEmpty) return const SizedBox.shrink();

    final accent = MoDialogStyle.accent(isDark);
    const height = 52.0;

    Widget primaryButton(SerialApplyOption option) => SizedBox(
      height: height,
      child: ElevatedButton(
        onPressed: _working ? null : () => _apply(option),
        style: ElevatedButton.styleFrom(
          backgroundColor: accent,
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
                option.label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
      ),
    );

    Widget outlinedButton(SerialApplyOption option) => SizedBox(
      height: height,
      child: OutlinedButton(
        onPressed: _working ? null : () => _apply(option),
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: accent),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Text(
          option.label,
          textAlign: TextAlign.center,
          style: TextStyle(fontWeight: FontWeight.bold, color: accent),
        ),
      ),
    );

    final primary = options.firstWhere(
      (o) => o.primary,
      orElse: () => options.first,
    );
    final secondary = options.where((o) => o != primary).toList();

    if (secondary.isEmpty) return primaryButton(primary);

    return Row(
      children: [
        Expanded(child: outlinedButton(secondary.first)),
        const SizedBox(width: 10),
        Expanded(child: primaryButton(primary)),
      ],
    );
  }

  Widget _loadFailure(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MoInlineMessage(text: _loadError!),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _open,
            child: Text(
              'Retry',
              style: TextStyle(color: MoDialogStyle.accent(isDark)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _form(
    bool isDark,
    SerialWizardSession session,
    List<String> serials,
    List<SerialApplyOption> options,
  ) {
    final invalid = session.validate(serials);
    final expected = session.expectedQty;

    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const MoFieldLabel('First SN'),
                    TextField(
                      controller: _first,
                      enabled: !_working,
                      textInputAction: TextInputAction.next,
                      style: moFieldTextStyle(context),
                      decoration: moFieldDecoration(
                        context,
                        hint: 'e.g. SN001',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const MoFieldLabel('Number of SN'),
                    TextField(
                      controller: _count,
                      enabled: !_working,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      style: moFieldTextStyle(context),
                      decoration: moFieldDecoration(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _working ? null : _generate,
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: const Text(
                'Generate',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: MoDialogStyle.accent(isDark),
                side: BorderSide(color: MoDialogStyle.accent(isDark)),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Produced Serial Numbers',
                  style: TextStyle(
                    fontSize: 13,
                    color: MoDialogStyle.label(isDark),
                  ),
                ),
              ),
              _CountChip(
                produced: serials.length,
                expected: expected,
                highlight: serials.length == expected,
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _serials,
            enabled: !_working,
            minLines: 5,
            maxLines: 8,
            keyboardType: TextInputType.multiline,
            onChanged: (_) => setState(() => _error = null),
            style: moFieldTextStyle(context),
            decoration: moFieldDecoration(
              context,
              hint: 'One serial number per line',
            ),
          ),
          if (invalid != null || _error != null) ...[
            const SizedBox(height: 12),
            MoInlineMessage(text: _error ?? invalid!),
          ],
          if (session.warning != null) ...[
            const SizedBox(height: 12),
            MoInlineMessage(text: session.warning!, isError: false),
          ],
          if (options.isNotEmpty) ...[
            const SizedBox(height: 16),
            for (final option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${option.label}  ',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextSpan(text: option.hint),
                    ],
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: MoDialogStyle.muted(isDark),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// "3 / 5" pill: green when every unit has a serial number, amber otherwise.
class _CountChip extends StatelessWidget {
  final int produced;
  final double expected;
  final bool highlight;

  const _CountChip({
    required this.produced,
    required this.expected,
    required this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = highlight ? Colors.green : Colors.orange;
    final expectedText = expected == expected.roundToDouble()
        ? expected.toStringAsFixed(0)
        : expected.toString();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$produced / $expectedText',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: isDark ? color.shade300 : color.shade800,
        ),
      ),
    );
  }
}
