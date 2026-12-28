import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'mo_dialog_kit.dart';

/// Asks for a quantity, for the order actions that take one: *Produce* (how
/// much to produce now; Odoo then offers a backorder for the rest) and
/// *Unbuild* (how much to take apart).
///
/// Returns the quantity, or null when cancelled. The value must be above zero,
/// and not above [max] when one is given. [readOnly] shows [initial] without
/// letting it change — a serial number is always one unit.
Future<double?> showMoQuantityDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required double initial,
  String unit = '',
  double? max,
  bool readOnly = false,
}) {
  return showDialog<double>(
    context: context,
    builder: (_) => MoQuantityDialog(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      initial: initial,
      unit: unit,
      max: max,
      readOnly: readOnly,
    ),
  );
}

class MoQuantityDialog extends StatefulWidget {
  final String title;
  final String message;
  final String confirmLabel;
  final double initial;
  final String unit;
  final double? max;
  final bool readOnly;

  const MoQuantityDialog({
    super.key,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.initial,
    this.unit = '',
    this.max,
    this.readOnly = false,
  });

  /// Why [text] is not a quantity this dialog accepts; null when it is.
  static String? validate(String text, {double? max}) {
    final value = double.tryParse(text.trim().replaceAll(',', '.'));
    if (value == null) return 'Enter a quantity';
    if (value <= 0) return 'The quantity must be greater than 0';
    if (max != null && value > max + 1e-9) {
      return 'The quantity cannot be more than ${_format(max)}';
    }
    return null;
  }

  static String _format(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);

  @override
  State<MoQuantityDialog> createState() => _MoQuantityDialogState();
}

class _MoQuantityDialogState extends State<MoQuantityDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: MoQuantityDialog._format(widget.initial),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = MoQuantityDialog.validate(_controller.text, max: widget.max);

    return MoAlertDialog(
      title: widget.title,
      onClose: () => Navigator.of(context).pop(),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message, style: const TextStyle(fontSize: 14)),
          const SizedBox(height: 16),
          MoFieldLabel(
            widget.unit.isEmpty ? 'Quantity' : 'Quantity (${widget.unit})',
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            readOnly: widget.readOnly,
            autofocus: !widget.readOnly,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            style: moFieldTextStyle(context),
            decoration: moFieldDecoration(context, hint: 'Quantity'),
            onChanged: (_) => setState(() {}),
          ),
          if (error != null && _controller.text.isNotEmpty) ...[
            const SizedBox(height: 8),
            MoInlineMessage(text: error),
          ],
        ],
      ),
      actions: MoDialogActions(
        onCancel: () => Navigator.of(context).pop(),
        actions: [
          MoDialogAction(
            widget.confirmLabel,
            error != null
                ? null
                : () => Navigator.of(context).pop(
                    double.parse(_controller.text.trim().replaceAll(',', '.')),
                  ),
          ),
        ],
      ),
    );
  }
}
