import 'dart:async';

import 'package:flutter/material.dart';

import '../../../models/component_lot.dart';
import '../../../models/stock_move.dart';
import '../../../service/component_lot_service.dart';
import 'mo_dialog_kit.dart';

/// Opens the "Pick From" list for a component: the lots/serials in stock in
/// the move's source location, with how much of each is free.
///
/// Returns the chosen [ComponentStock], or null when cancelled. Lots already on
/// the component's lines ([usedLotIds]) are listed but cannot be picked twice.
Future<ComponentStock?> showComponentStockPickerDialog(
  BuildContext context, {
  required ComponentLotService service,
  required StockMove move,
  Set<int> usedLotIds = const {},
}) {
  return showDialog<ComponentStock>(
    context: context,
    builder: (_) => _StockPickerDialog(
      service: service,
      move: move,
      usedLotIds: usedLotIds,
    ),
  );
}

class _StockPickerDialog extends StatefulWidget {
  final ComponentLotService service;
  final StockMove move;
  final Set<int> usedLotIds;

  const _StockPickerDialog({
    required this.service,
    required this.move,
    required this.usedLotIds,
  });

  @override
  State<_StockPickerDialog> createState() => _StockPickerDialogState();
}

class _StockPickerDialogState extends State<_StockPickerDialog> {
  final _controller = TextEditingController();
  Timer? _debounce;

  List<ComponentStock> _stock = const [];
  bool _loading = true;
  bool _failed = false;

  /// Guards against a slow response for an old query overwriting a newer one.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String query) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(query));
    setState(() {});
  }

  Future<void> _search(String query) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final stock = await widget.service.searchStock(widget.move, query: query);
      if (!mounted || request != _request) return;
      setState(() {
        _stock = stock;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _stock = const [];
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = widget.move.isSerialTracked ? 'serial number' : 'lot';
    final typed = _controller.text.trim();

    final available =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    final listHeight = (available * 0.42).clamp(140.0, 340.0);

    return MoAlertDialog(
      title: 'Pick a $label',
      subtitle: widget.move.productId?.length == 2
          ? widget.move.productId![1]?.toString()
          : null,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            onChanged: _onChanged,
            textInputAction: TextInputAction.search,
            style: moFieldTextStyle(context),
            decoration: moFieldDecoration(
              context,
              hint: 'Search by $label',
              suffixIcon: typed.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: Icon(
                        Icons.close,
                        size: 18,
                        color: isDark ? Colors.white54 : Colors.grey[600],
                      ),
                      onPressed: () {
                        _controller.clear();
                        _onChanged('');
                      },
                    ),
            ),
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: listHeight),
            child: Stack(
              children: [
                ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    for (final stock in _stock) _row(stock, isDark),
                    if (!_loading && !_failed && _stock.isEmpty)
                      _message(
                        'Nothing in stock for this component in ${_where()}.',
                        isDark,
                      ),
                    if (_failed)
                      _message(
                        'Could not load the stock.',
                        isDark,
                        action: TextButton(
                          onPressed: () => _search(_controller.text),
                          child: Text(
                            'Retry',
                            style: TextStyle(
                              color: MoDialogStyle.accent(isDark),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (_loading)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: MoDialogStyle.accent(isDark),
                      backgroundColor: Colors.transparent,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      actions: MoDialogActions(
        actions: const [],
        onCancel: () => Navigator.of(context).pop(),
      ),
    );
  }

  String _where() {
    final location = widget.move.locationId;
    return location != null && location.length > 1
        ? location[1].toString()
        : 'the source location';
  }

  Widget _row(ComponentStock stock, bool isDark) {
    final used = widget.usedLotIds.contains(stock.lotId);
    final free = stock.available > 0;
    final subtitleColor = used
        ? MoDialogStyle.muted(isDark)
        : free
        ? (isDark ? Colors.green[300] : Colors.green[700])
        : (isDark ? Colors.orange[300] : Colors.orange[800]);

    final detail = used
        ? 'Already added'
        : [
            if (stock.locationName.isNotEmpty) stock.locationName,
            'Available: ${_qty(stock.available)}',
            if ((stock.onHand - stock.available).abs() > 1e-9)
              'On hand: ${_qty(stock.onHand)}',
          ].join(' · ');

    return InkWell(
      onTap: used ? null : () => Navigator.of(context).pop(stock),
      borderRadius: BorderRadius.circular(8),
      child: Opacity(
        opacity: used ? 0.55 : 1,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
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
                color: isDark ? Colors.white54 : Colors.black45,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      stock.lotName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: MoDialogStyle.text(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      style: TextStyle(fontSize: 12, color: subtitleColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _message(String text, bool isDark, {Widget? action}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: MoDialogStyle.label(isDark),
          ),
        ),
        if (action != null) action,
      ],
    ),
  );

  static String _qty(double qty) => qty == qty.roundToDouble()
      ? qty.toStringAsFixed(0)
      : qty.toStringAsFixed(2);
}
