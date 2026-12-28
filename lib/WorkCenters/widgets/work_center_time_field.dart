import 'package:flutter/material.dart';

import '../../BoM/model/bom_models.dart';
import '../../BoM/widgets/bom_fields.dart';
import '../../MO/pages/MoForm/widgets/mo_form/dialogs/mo_dialog_kit.dart';
import '../../shared/widgets/duration_picker_sheet.dart';
import '../../shared/widgets/mobo/mobo_form_field.dart';

/// A work center time (setup / cleanup) chosen with the shared duration wheel
/// instead of typed.
///
/// [controller] keeps holding the time as plain minutes (`7.5`), exactly as the
/// typed field did, so everything that reads it is unchanged. The field itself
/// shows it as `HH:MM`, and a value is only written back when the user picks
/// one — an untouched `7.5` stays `7.5`.
class WorkCenterTimeField extends StatefulWidget {
  final TextEditingController controller;
  final ValueChanged<double> onPicked;

  /// Draws the field in the style of the dialogs rather than of the forms.
  final bool inDialog;

  const WorkCenterTimeField({
    super.key,
    required this.controller,
    required this.onPicked,
    this.inDialog = false,
  });

  @override
  State<WorkCenterTimeField> createState() => _WorkCenterTimeFieldState();
}

class _WorkCenterTimeFieldState extends State<WorkCenterTimeField> {
  final TextEditingController _display = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(WorkCenterTimeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
      _sync();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    _display.dispose();
    super.dispose();
  }

  double get _minutes => parseDecimal(widget.controller.text) ?? 0;

  void _sync() {
    final text = formatClock(_minutes);
    if (_display.text != text) _display.text = text;
  }

  Future<void> _pick() async {
    FocusScope.of(context).unfocus();
    final picked = await showDurationPickerSheet(
      context,
      initial: formatClock(_minutes),
    );
    final minutes = picked == null ? null : minutesFromClock(picked);
    if (minutes == null || !mounted) return;
    widget.controller.text = formatQuantity(minutes);
    widget.onPicked(minutes);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.inDialog) {
      return TextField(
        controller: _display,
        readOnly: true,
        onTap: _pick,
        style: moFieldTextStyle(context),
        decoration: moFieldDecoration(context, hint: '00:00'),
      );
    }
    return MoboTextField(
      controller: _display,
      hintText: '00:00',
      readOnly: true,
      onTap: _pick,
    );
  }
}
