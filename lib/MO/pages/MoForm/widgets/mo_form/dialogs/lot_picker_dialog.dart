import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../../../core/colors/app_colors.dart';
import '../../../../../../shared/services/lot_service.dart';
import '../../../models/mo_lot_info.dart';
import '../../../service/mo_production_service.dart';
import 'mo_dialog_kit.dart';

/// What the picker returns: an existing lot, or a name to create/use.
class LotPickerResult {
  final LotOption? lot;
  final String? newName;

  const LotPickerResult.existing(LotOption this.lot) : newName = null;
  const LotPickerResult.create(String this.newName) : lot = null;
}

/// Opens the lot/serial picker for a manufacturing order.
///
/// It is the touch version of the many2one on `lot_producing_id`: type to
/// search the product's lots, pick one, or choose *Create "…"* to use a new
/// name. Candidates follow the field's `domain` and `check_company`, so only the
/// order's product, and lots of its company, are offered.
Future<LotPickerResult?> showLotPickerDialog(
  BuildContext context, {
  required MoProductionService service,
  required MoLotInfo info,
}) {
  return showDialog<LotPickerResult>(
    context: context,
    builder: (_) => _LotPickerDialog(service: service, info: info),
  );
}

class _LotPickerDialog extends StatefulWidget {
  final MoProductionService service;
  final MoLotInfo info;

  const _LotPickerDialog({required this.service, required this.info});

  @override
  State<_LotPickerDialog> createState() => _LotPickerDialogState();
}

class _LotPickerDialogState extends State<_LotPickerDialog> {
  final _controller = TextEditingController();
  Timer? _debounce;

  List<LotOption> _lots = const [];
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
    // Re-render now so the "Create" row follows what is typed.
    setState(() {});
  }

  Future<void> _search(String query) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final lots = await widget.service.searchLots(widget.info, query: query);
      if (!mounted || request != _request) return;
      setState(() {
        _lots = lots;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _lots = const [];
        _loading = false;
        _failed = true;
      });
    }
  }

  /// A lot already called exactly what was typed makes "Create" pointless, as
  /// in the many2one dropdown.
  bool get _canCreate {
    final typed = _controller.text.trim();
    if (typed.isEmpty) return false;
    return !_lots.any((lot) => lot.name.toLowerCase() == typed.toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = LotService.fieldLabel(widget.info.tracking);
    final typed = _controller.text.trim();

    // The list takes the room it needs, up to a share of the screen that
    // leaves space for the keyboard.
    final available =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    final listHeight = (available * 0.42).clamp(140.0, 340.0);

    return MoAlertDialog(
      title: 'Select $label',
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
              hint: 'Search or type a new one',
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
                    if (_canCreate)
                      _LotRow(
                        icon: Icons.add_circle_outline_rounded,
                        iconColor: AppColors.primary,
                        title: 'Create "$typed"',
                        titleColor: AppColors.primary,
                        subtitle: 'Use as a new ${label.toLowerCase()}',
                        isDark: isDark,
                        onTap: () => Navigator.of(
                          context,
                        ).pop(LotPickerResult.create(typed)),
                      ),
                    for (final lot in _lots)
                      _LotRow(
                        icon: Icons.qr_code_2_rounded,
                        title: lot.name,
                        subtitle: 'On hand: ${_formatQty(lot.onHand)}',
                        subtitleColor: lot.onHand > 0
                            ? (isDark ? Colors.green[300] : Colors.green[700])
                            : (isDark
                                  ? Colors.orange[300]
                                  : Colors.orange[800]),
                        isDark: isDark,
                        onTap: () => Navigator.of(
                          context,
                        ).pop(LotPickerResult.existing(lot)),
                      ),
                    if (!_loading && !_failed && _lots.isEmpty && !_canCreate)
                      _centered(
                        'No ${label.toLowerCase()}s yet for this product.\n'
                        'Type one above, or use Generate.',
                        isDark,
                      ),
                    if (_failed)
                      _centered(
                        'Could not load ${label.toLowerCase()}s.',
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

  Widget _centered(String text, bool isDark, {Widget? action}) => Padding(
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

  static String _formatQty(double qty) => qty == qty.roundToDouble()
      ? qty.toStringAsFixed(0)
      : qty.toStringAsFixed(2);
}

/// One option in the list: icon, name and a quiet second line.
class _LotRow extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final Color? titleColor;
  final String subtitle;
  final Color? subtitleColor;
  final bool isDark;
  final VoidCallback onTap;

  const _LotRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isDark,
    required this.onTap,
    this.iconColor,
    this.titleColor,
    this.subtitleColor,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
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
              icon,
              size: 20,
              color: iconColor ?? (isDark ? Colors.white54 : Colors.black45),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: titleColor ?? MoDialogStyle.text(isDark),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: subtitleColor ?? MoDialogStyle.muted(isDark),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
