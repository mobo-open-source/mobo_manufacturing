import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/stock_move.dart';
import 'mo_dialog_kit.dart';
import '../../../../../../shared/widgets/mobo/mobo_loader.dart';

/// What the operator asked for in the Generate / Import dialog.
class ComponentGenerateRequest {
  final bool isImport;

  /// *First SN* / *First Lot* of the run (generate only).
  final String first;

  /// Serial tracking: how many serial numbers. Lot tracking: the quantity of
  /// each lot (Odoo's *Quantity per lot*).
  final int count;

  /// Pasted list, one lot/serial per line (import only).
  final String lotText;

  /// Lot tracking: the quantity to split into lots.
  final double? totalQuantity;

  /// Odoo's *Keep current lines*. Off (the default) replaces every existing
  /// line with the generated ones; on adds to them.
  final bool keepLines;

  const ComponentGenerateRequest({
    required this.isImport,
    this.first = '',
    this.count = 0,
    this.lotText = '',
    this.totalQuantity,
    this.keepLines = false,
  });
}

/// Odoo's *Generate Serial/Lot numbers* and *Import Serials/Lots* windows for a
/// component line, shown when the operation type allows creating new
/// lots/serials for components.
///
/// Returns the request to run, or null when cancelled. The dialog only
/// validates the form; `ComponentLotService.generate` does the work, so the
/// names always come from the server's own series rules.
Future<ComponentGenerateRequest?> showComponentGenerateDialog(
  BuildContext context, {
  required StockMove move,
  required bool isImport,

  /// Pre-fills *First Serial Number* — Odoo 20 does so from the product's lot
  /// sequence when the window opens.
  String? initialFirst,

  /// Odoo 19's **New** button: fetches the next number of the product's
  /// sequence. Null hides the button (other versions have none).
  Future<String?> Function()? onNew,
}) {
  return showDialog<ComponentGenerateRequest>(
    context: context,
    builder: (_) => _GenerateDialog(
      move: move,
      isImport: isImport,
      initialFirst: initialFirst,
      onNew: onNew,
    ),
  );
}

class _GenerateDialog extends StatefulWidget {
  final StockMove move;
  final bool isImport;
  final String? initialFirst;
  final Future<String?> Function()? onNew;

  const _GenerateDialog({
    required this.move,
    required this.isImport,
    this.initialFirst,
    this.onNew,
  });

  @override
  State<_GenerateDialog> createState() => _GenerateDialogState();
}

class _GenerateDialogState extends State<_GenerateDialog> {
  final _first = TextEditingController();
  final _count = TextEditingController();
  final _total = TextEditingController();
  final _text = TextEditingController();
  String? _error;

  /// *Keep current lines* — off by default, as in Odoo.
  bool _keepLines = false;
  bool _fetchingNew = false;

  bool get _isSerial => widget.move.isSerialTracked;

  @override
  void initState() {
    super.initState();
    final planned = widget.move.toConsume ?? 0;
    // Odoo opens the window with the planned quantity (or 2 when there is none),
    // and, for lots, the quantity already received as the total.
    _count.text = planned >= 1 ? planned.floor().toString() : '2';
    if (!_isSerial) {
      final received = widget.move.quantity ?? 0;
      _total.text = _trim(received > 0 ? received : planned);
    }
    if (widget.initialFirst != null) _first.text = widget.initialFirst!;
  }

  /// Odoo 19's **New**: the next number of the product's sequence.
  Future<void> _fetchNew() async {
    setState(() {
      _fetchingNew = true;
      _error = null;
    });
    final next = await widget.onNew!();
    if (!mounted) return;
    setState(() {
      _fetchingNew = false;
      if (next == null) {
        _error = 'This product has no lot/serial number sequence.';
      } else {
        _first.text = next;
      }
    });
  }

  @override
  void dispose() {
    _first.dispose();
    _count.dispose();
    _total.dispose();
    _text.dispose();
    super.dispose();
  }

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  String get _title {
    final lot = !_isSerial;
    if (widget.isImport) return lot ? 'Import Lots' : 'Import Serials';
    return lot ? 'Generate Lot numbers' : 'Generate Serial numbers';
  }

  void _submit() {
    if (widget.isImport) {
      if (_text.text.trim().isEmpty) {
        setState(
          () =>
              _error = 'Paste the lot/serial numbers to import, one per line.',
        );
        return;
      }
      Navigator.of(
        context,
      ).pop(ComponentGenerateRequest(isImport: true, lotText: _text.text));
      return;
    }

    final first = _first.text.trim();
    final count = int.tryParse(_count.text.trim()) ?? 0;
    final total = double.tryParse(_total.text.trim());

    if (first.isEmpty) {
      setState(
        () => _error = _isSerial
            ? 'Please specify the first serial number you would like to use.'
            : 'Please specify the first lot number you would like to use.',
      );
      return;
    }
    if (count < 1) {
      setState(
        () => _error = _isSerial
            ? 'The number of Serial Numbers to generate must be greater than zero.'
            : 'The quantity per lot should always be a positive value.',
      );
      return;
    }
    // More serial numbers than units to consume could never be applied, and a
    // mistyped extra zero would make the server build a huge list.
    final planned = widget.move.toConsume ?? 0;
    if (_isSerial && planned > 0 && count > planned) {
      setState(
        () => _error =
            'That is more serial numbers than the quantity to consume.',
      );
      return;
    }
    if (!_isSerial && (total == null || total <= 0)) {
      setState(() => _error = 'Enter the quantity to split into lots.');
      return;
    }

    Navigator.of(context).pop(
      ComponentGenerateRequest(
        isImport: false,
        first: first,
        count: count,
        totalQuantity: _isSerial ? null : total,
        keepLines: _keepLines,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final product = widget.move.productId?.length == 2
        ? widget.move.productId![1]?.toString()
        : null;

    return MoAlertDialog(
      title: _title,
      subtitle: product,
      content: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.isImport) ...[
              MoFieldLabel(_isSerial ? 'Serial numbers' : 'Lot numbers'),
              TextField(
                controller: _text,
                minLines: 6,
                maxLines: 10,
                keyboardType: TextInputType.multiline,
                onChanged: (_) => setState(() => _error = null),
                style: moFieldTextStyle(context),
                decoration: moFieldDecoration(
                  context,
                  hint: _isSerial
                      ? 'One serial number per line'
                      : 'One lot per line',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _isSerial
                    ? 'One serial number per line.'
                    : 'One lot per line. Put the quantity after a semicolon or '
                          'a tab, e.g. LOT0001;5.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: MoDialogStyle.muted(isDark),
                ),
              ),
            ] else ...[
              MoFieldLabel(_isSerial ? 'First SN' : 'First Lot'),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _first,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setState(() => _error = null),
                      style: moFieldTextStyle(context),
                      decoration: moFieldDecoration(
                        context,
                        hint: 'e.g. SN001',
                      ),
                    ),
                  ),
                  if (widget.onNew != null) ...[
                    const SizedBox(width: 10),
                    SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: _fetchingNew ? null : _fetchNew,
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: MoDialogStyle.accent(isDark)),
                          foregroundColor: MoDialogStyle.accent(isDark),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: _fetchingNew
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: MoboLoader(),
                              )
                            : const Text(
                                'New',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              MoFieldLabel(_isSerial ? 'Number of SN' : 'Quantity per lot'),
              TextField(
                controller: _count,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() => _error = null),
                style: moFieldTextStyle(context),
                decoration: moFieldDecoration(context),
              ),
              if (!_isSerial) ...[
                const SizedBox(height: 16),
                const MoFieldLabel('Total quantity'),
                TextField(
                  controller: _total,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() => _error = null),
                  style: moFieldTextStyle(context),
                  decoration: moFieldDecoration(context),
                ),
              ],
            ],
            const SizedBox(height: 16),
            // Odoo's "Keep current lines", off by default: generating replaces
            // the lines now on the component instead of adding to them.
            InkWell(
              onTap: () => setState(() => _keepLines = !_keepLines),
              borderRadius: BorderRadius.circular(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: _keepLines,
                    activeColor: MoDialogStyle.accent(isDark),
                    checkColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    onChanged: (value) =>
                        setState(() => _keepLines = value ?? false),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Keep current lines',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: MoDialogStyle.text(isDark),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _keepLines
                                ? 'The new lines are added to the current ones.'
                                : 'The current lines are replaced by the new ones.',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: MoDialogStyle.muted(isDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              MoInlineMessage(text: _error!),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
      actions: MoDialogActions(
        actions: [
          MoDialogAction(widget.isImport ? 'IMPORT' : 'GENERATE', _submit),
        ],
        onCancel: () => Navigator.of(context).pop(),
      ),
    );
  }
}
