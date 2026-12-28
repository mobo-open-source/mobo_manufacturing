import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../../../core/colors/app_colors.dart';
import '../../../../../../shared/utils/odoo_error.dart';
import '../../../models/component_lot.dart';
import '../../../models/stock_move.dart';
import '../../../service/component_lot_service.dart';
import 'component_generate_dialog.dart';
import 'component_stock_picker_dialog.dart';
import 'mo_dialog_kit.dart';
import '../../../../../../shared/widgets/mobo/mobo_loader.dart';

/// Opens the lot/serial numbers of one component of a manufacturing order —
/// what the **Details** button on a component line opens in Odoo.
///
/// A tracked component is consumed through lot/serial lines rather than a
/// typed quantity, so this is where the operator says *which* lots or serial
/// numbers go into the order: take them from stock, adjust the quantity of a lot,
/// remove one, and (when the operation type allows) generate or import new ones.
///
/// Every action is applied to Odoo straight away and the list is re-read, so
/// the dialog always shows what the server holds. The caller should refresh the
/// order when the dialog closes. [readOnly] shows the lines of a finished or
/// cancelled order without the buttons.
Future<void> showComponentLotsDialog(
  BuildContext context, {
  required StockMove move,
  required int moId,
  bool readOnly = false,
  ComponentLotService? service,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ComponentLotsDialog(
      move: move,
      moId: moId,
      readOnly: readOnly,
      service: service ?? ComponentLotService(),
    ),
  );
}

class _ComponentLotsDialog extends StatefulWidget {
  final StockMove move;
  final int moId;
  final bool readOnly;
  final ComponentLotService service;

  const _ComponentLotsDialog({
    required this.move,
    required this.moId,
    required this.readOnly,
    required this.service,
  });

  @override
  State<_ComponentLotsDialog> createState() => _ComponentLotsDialogState();
}

class _ComponentLotsDialogState extends State<_ComponentLotsDialog> {
  List<ComponentLotLine> _lines = const [];
  ComponentTotals? _totals;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  /// One quantity box per lot line.
  final Map<int, TextEditingController> _quantityBoxes = {};

  bool get _canEdit => !widget.readOnly && !_busy;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    for (final box in _quantityBoxes.values) {
      box.dispose();
    }
    super.dispose();
  }

  /// Re-reads the lines and totals from the server.
  Future<void> _reload() async {
    try {
      final lines = await widget.service.loadLines(widget.move.id);
      final totals = await widget.service.loadTotals(widget.move.id);
      if (!mounted) return;
      setState(() {
        _lines = lines;
        _totals = totals;
        _loading = false;
        _syncQuantityBoxes();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = odooErrorMessage(
          e,
          fallback: 'Could not load the lot/serial numbers.',
        );
      });
    }
  }

  void _syncQuantityBoxes() {
    final ids = _lines.map((line) => line.id).toSet();
    _quantityBoxes.removeWhere((id, box) {
      final gone = !ids.contains(id);
      if (gone) box.dispose();
      return gone;
    });
    for (final line in _lines) {
      final text = _format(line.quantity);
      final box = _quantityBoxes.putIfAbsent(
        line.id,
        () => TextEditingController(text: text),
      );
      if (box.text != text && !_busy) box.text = text;
    }
  }

  /// Runs one change, then shows the server's state whether it worked or not.
  Future<void> _run(Future<void> Function() change, String failure) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await change();
    } catch (e) {
      if (mounted) {
        setState(() => _error = odooErrorMessage(e, fallback: failure));
      }
    }
    await _reload();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _addFromStock() async {
    final stock = await showComponentStockPickerDialog(
      context,
      service: widget.service,
      move: widget.move,
      usedLotIds: {
        for (final line in _lines)
          if (line.lotId != null) line.lotId!,
      },
    );
    if (stock == null || !mounted) return;
    await _run(
      () => widget.service.addFromStock(widget.move, widget.moId, stock),
      'Could not add the lot/serial number.',
    );
  }

  Future<void> _generate({required bool isImport}) async {
    // Odoo 20 fills the first serial number in from the product's sequence when
    // the window opens; 19 has a New button that fetches it on demand.
    final major = await widget.service.serverMajor();
    if (!mounted) return;
    String? initialFirst;
    Future<String?> Function()? onNew;
    if (!isImport) {
      if (major >= 20) {
        initialFirst = await widget.service.suggestFirstSerial(
          widget.move,
          consume: false,
        );
      } else if (major == 19) {
        onNew = () =>
            widget.service.suggestFirstSerial(widget.move, consume: true);
      }
    }
    if (!mounted) return;

    final request = await showComponentGenerateDialog(
      context,
      move: widget.move,
      isImport: isImport,
      initialFirst: initialFirst,
      onNew: onNew,
    );
    if (request == null || !mounted) return;
    await _run(() async {
      final added = await widget.service.generate(
        widget.move,
        widget.moId,
        isImport: request.isImport,
        first: request.first,
        count: request.count,
        lotText: request.lotText,
        totalQuantity: request.totalQuantity,
        keepLines: request.keepLines,
      );
      if (added == 0) {
        throw StateError('Nothing was generated.');
      }
    }, 'Could not generate the lot/serial numbers.');
  }

  Future<void> _setQuantity(ComponentLotLine line) async {
    final box = _quantityBoxes[line.id];
    final value = double.tryParse(box?.text.trim() ?? '');
    if (value == null || value <= 0) {
      // Put back what the server has instead of leaving an invalid entry.
      box?.text = _format(line.quantity);
      setState(() => _error = 'You can only enter positive quantities.');
      return;
    }
    if ((value - line.quantity).abs() < 1e-9) return;
    await _run(
      () =>
          widget.service.setQuantity(widget.move, widget.moId, line.id, value),
      'Could not change the quantity.',
    );
  }

  Future<void> _remove(ComponentLotLine line) => _run(
    () => widget.service.removeLine(widget.move, widget.moId, line.id),
    'Could not remove the line.',
  );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final product = widget.move.productId?.length == 2
        ? widget.move.productId![1]?.toString()
        : null;
    final missingLot = _lines.any((line) => line.isMissingLot);

    // Changes are applied as they are made; going back mid-change would hide
    // the result of a call that is still running.
    return PopScope(
      canPop: !_busy,
      child: MoAlertDialog(
        title: widget.move.isSerialTracked
            ? 'Serial Numbers'
            : 'Lot/Serial Numbers',
        subtitle: product,
        content: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _summary(isDark),
              if (_busy)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: MoDialogStyle.accent(isDark),
                    backgroundColor: Colors.transparent,
                  ),
                ),
              // The buttons come first: a component can carry dozens of lines,
              // and they would otherwise sit below the fold.
              if (!widget.readOnly && !_loading) ...[
                const SizedBox(height: 14),
                _actionButtons(isDark),
              ],
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: MoboLoader()),
                )
              else if (_lines.isEmpty)
                _empty(isDark)
              else
                for (final line in _lines) _lineRow(line, isDark),
              if (missingLot) ...[
                const SizedBox(height: 12),
                const MoInlineMessage(
                  text:
                      'A line has no lot/serial number. Odoo needs one before '
                      'this order can be marked as done.',
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                MoInlineMessage(text: _error!),
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
        actions: MoDialogActions(
          cancelLabel: 'Done',
          busy: false,
          onCancel: _busy ? null : () => Navigator.of(context).pop(),
          actions: const [],
        ),
      ),
    );
  }

  /// "To consume" next to "Selected", green once they match.
  Widget _summary(bool isDark) {
    final totals = _totals;
    final matches =
        totals != null && (totals.consumed - totals.toConsume).abs() < 1e-9;
    final selectedColor = matches
        ? (isDark ? Colors.green[300] : Colors.green[700])
        : (isDark ? Colors.orange[300] : Colors.orange[800]);

    Widget stat(String label, String value, Color? color) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: MoDialogStyle.fieldFill(isDark),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: MoDialogStyle.label(isDark),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: color ?? MoDialogStyle.text(isDark),
              ),
            ),
          ],
        ),
      ),
    );

    return Row(
      children: [
        stat(
          'To consume',
          totals == null ? '-' : _format(totals.toConsume),
          null,
        ),
        const SizedBox(width: 10),
        stat(
          'Selected',
          totals == null ? '-' : _format(totals.consumed),
          selectedColor,
        ),
      ],
    );
  }

  Widget _empty(bool isDark) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Text(
      widget.readOnly
          ? 'No lot/serial numbers were recorded.'
          : 'No lot/serial number selected yet.\nAdd one from stock below.',
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 13,
        height: 1.4,
        color: MoDialogStyle.label(isDark),
      ),
    ),
  );

  Widget _lineRow(ComponentLotLine line, bool isDark) {
    final editableQuantity = _canEdit && !widget.move.isSerialTracked;

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xffEFF1F3),
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.qr_code_2_rounded,
            size: 20,
            color: line.isMissingLot
                ? AppColors.error
                : (isDark ? Colors.white54 : Colors.black45),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.isMissingLot ? 'No lot/serial number' : line.lotName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontStyle: line.isMissingLot
                        ? FontStyle.italic
                        : FontStyle.normal,
                    color: line.isMissingLot
                        ? AppColors.error
                        : MoDialogStyle.text(isDark),
                  ),
                ),
                if (line.locationName.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    line.locationName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: MoDialogStyle.muted(isDark),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 72,
            child: editableQuantity
                ? TextField(
                    controller: _quantityBoxes[line.id],
                    textAlign: TextAlign.end,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    style: moFieldTextStyle(context),
                    decoration: moFieldDecoration(context),
                    onSubmitted: (_) => _setQuantity(line),
                    onTapOutside: (_) {
                      FocusManager.instance.primaryFocus?.unfocus();
                      _setQuantity(line);
                    },
                  )
                : Text(
                    // A serial number is always one unit; "1 Units" reads badly.
                    '${_format(line.quantity)}'
                    '${widget.move.isSerialTracked || line.uomName.isEmpty ? '' : ' ${line.uomName}'}',
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: MoDialogStyle.text(isDark),
                    ),
                  ),
          ),
          if (!widget.readOnly)
            IconButton(
              tooltip: 'Remove',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: isDark ? Colors.white54 : Colors.grey[600],
              ),
              onPressed: _busy ? null : () => _remove(line),
            )
          else
            const SizedBox(width: 4),
        ],
      ),
    );
  }

  Widget _actionButtons(bool isDark) {
    final accent = MoDialogStyle.accent(isDark);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );

    Widget button(IconData icon, String label, VoidCallback? onPressed) =>
        OutlinedButton.icon(
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          label: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: accent,
            side: BorderSide(color: accent),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: shape,
          ),
        );

    final move = widget.move;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        button(
          Icons.add_circle_outline_rounded,
          'Add from stock',
          _canEdit ? _addFromStock : null,
        ),
        if (move.canGenerateLots || move.canImportLots) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              if (move.canGenerateLots)
                Expanded(
                  child: button(
                    Icons.auto_awesome_rounded,
                    'Generate',
                    _canEdit ? () => _generate(isImport: false) : null,
                  ),
                ),
              if (move.canGenerateLots && move.canImportLots)
                const SizedBox(width: 10),
              if (move.canImportLots)
                Expanded(
                  child: button(
                    Icons.playlist_add_rounded,
                    'Import',
                    _canEdit ? () => _generate(isImport: true) : null,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  static String _format(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);
}
