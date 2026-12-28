import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../../core/colors/app_colors.dart';
import '../../../../../shared/services/lot_service.dart';
import '../../bloc/mo_form/mo_form_bloc.dart';
import '../../bloc/mo_form/mo_form_event.dart';
import '../../models/mo_lot_info.dart';
import 'dialogs/lot_picker_dialog.dart';
import 'dialogs/mo_dialog_kit.dart';
import '../../../../../shared/widgets/mobo/mobo_loader.dart';

/// The *Lot/Serial Number* field of the manufacturing order, with the buttons
/// Odoo puts beside it, laid out as one compact row like the fields around it:
/// the label on the left (with a short reason while nothing is set) and, on the
/// right, the value followed by small inline actions.
///
/// Why it matters: a tracked finished product cannot be marked as done without
/// one, and Odoo stops with *You need to supply a Lot/Serial Number for
/// product…*. In the web form the operator creates it with the **+** button next
/// to the field; this is that field.
///
/// Which controls show up, and when, follows the Odoo 17/18/19/20 form views —
/// see [MoLotInfo] for the rules and the per-version differences. Every action
/// is a BLoC event, so the order is reloaded from the server afterwards and the
/// screen always shows what Odoo holds.
class MoLotSerialSection extends StatefulWidget {
  /// The `mrp.production` record (one `search_read` row).
  final Map<dynamic, dynamic> mo;

  /// True while a lot/serial operation is in flight.
  final bool isBusy;

  const MoLotSerialSection({super.key, required this.mo, this.isBusy = false});

  @override
  State<MoLotSerialSection> createState() => _MoLotSerialSectionState();
}

class _MoLotSerialSectionState extends State<MoLotSerialSection> {
  /// Server major version; 0 until resolved (a single preferences read).
  int _major = 0;

  /// Names of the lot(s) currently set.
  List<LotOption> _lots = const [];

  /// `lotIds` the names in [_lots] were loaded for.
  List<int> _loadedFor = const [];

  /// The last name lookup failed; shown instead of an endless "…".
  bool _namesFailed = false;

  /// A failed lookup is retried on a later rebuild, but not on every one: the
  /// page rebuilds each second while a work order timer runs.
  DateTime? _retryNamesAfter;

  @override
  void initState() {
    super.initState();
    _resolveMajor();
  }

  @override
  void didUpdateWidget(covariant MoLotSerialSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refreshLotNames();
  }

  Future<void> _resolveMajor() async {
    final major = await context
        .read<MoFormBloc>()
        .productionService
        .serverMajor();
    if (!mounted) return;
    setState(() => _major = major);
    _refreshLotNames();
  }

  MoLotInfo get _info => MoLotInfo.fromMo(widget.mo, major: _major);

  /// Fetches names when the set of lots changed — needed on 19, where the
  /// many2many only carries ids, and harmless elsewhere.
  Future<void> _refreshLotNames() async {
    if (_major == 0) return;
    final info = _info;
    final unchanged =
        info.lotIds.length == _loadedFor.length &&
        info.lotIds.every(_loadedFor.contains);
    if (unchanged) {
      final retryAt = _retryNamesAfter;
      if (!_namesFailed ||
          retryAt == null ||
          DateTime.now().isBefore(retryAt)) {
        return;
      }
    }
    _loadedFor = info.lotIds;
    _retryNamesAfter = null;

    final bloc = context.read<MoFormBloc>();
    try {
      final lots = await bloc.productionService.loadProducingLots(info);
      if (!mounted) return;
      setState(() {
        _lots = lots;
        _namesFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _namesFailed = true;
        _retryNamesAfter = DateTime.now().add(const Duration(seconds: 10));
      });
    }
  }

  int? get _moId {
    final id = widget.mo['id'];
    return id is int ? id : int.tryParse('$id');
  }

  @override
  Widget build(BuildContext context) {
    if (_major == 0) return const SizedBox.shrink();

    final info = _info;
    if (!info.isVisible) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final needsLot =
        info.requiredToFinish &&
        info.isOpen &&
        !info.hasLots &&
        !info.showsSerialCount;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          // The label, and — only until something is set — why it matters.
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                LotService.fieldLabel(info.tracking),
                style: TextStyle(
                  fontWeight: FontWeight.w400,
                  color: isDark ? Colors.white70 : const Color(0xff7F7F7F),
                ),
              ),
              if (needsLot && !widget.isBusy)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Required to finish',
                    style: TextStyle(
                      fontSize: 11,
                      color: MoDialogStyle.muted(isDark),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: _trailing(info, isDark),
            ),
          ),
        ],
      ),
    );
  }

  /// Everything on the right of the label: the value and the actions that
  /// apply, in one wrapping line.
  Widget _trailing(MoLotInfo info, bool isDark) {
    // A spinner in place of the controls while the server works.
    if (widget.isBusy) {
      return SizedBox(
        height: 20,
        width: 20,
        child: MoboLoader(color: MoDialogStyle.accent(isDark)),
      );
    }

    final moId = _moId;
    final bloc = context.read<MoFormBloc>();
    final hasValue = info.hasLots || info.showsSerialCount;
    final canAct = moId != null;

    final actions = <Widget>[
      if (canAct && info.canPick && info.hasLots)
        _IconAction(
          icon: Icons.edit_outlined,
          tooltip: 'Change',
          isDark: isDark,
          onPressed: () => _pick(info, moId),
        ),
      if (canAct && info.canClear)
        _IconAction(
          icon: Icons.close_rounded,
          tooltip: 'Clear',
          isDark: isDark,
          onPressed: () => bloc.add(ClearProducingLot(moId)),
        ),
    ];

    final chips = <Widget>[
      if (canAct && info.canGenerate)
        _ActionChip(
          icon: info.hasLots ? Icons.edit_outlined : Icons.add_rounded,
          // The full per-version wording is the tooltip; the field's own label
          // already says what is being generated.
          label: info.major >= 20 && info.isSerial && info.hasLots
              ? 'Edit'
              : 'Generate',
          tooltip: info.generateLabel,
          primary: !info.hasLots,
          isDark: isDark,
          onPressed: () => bloc.add(GenerateProducingLot(moId)),
        ),
      if (canAct && info.canPick && !info.hasLots)
        _ActionChip(
          label: 'Select',
          isDark: isDark,
          onPressed: () => _pick(info, moId),
        ),
      if (canAct && info.canMassProduce)
        _ActionChip(
          label: 'Mass Produce',
          isDark: isDark,
          onPressed: () => bloc.add(OpenSerialMassProduce(moId)),
        ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) => Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 6,
        children: [
          if (hasValue)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: _value(info, isDark),
            )
          else if (chips.isEmpty && actions.isEmpty)
            // Nothing to set and nothing to do: a finished order without one.
            Text(
              'Not set',
              style: TextStyle(
                fontSize: 14,
                color: isDark ? Colors.white38 : Colors.black38,
              ),
            ),
          ...actions,
          ...chips,
        ],
      ),
    );
  }

  /// The current value, in the same weight as every other detail row.
  Widget _value(MoLotInfo info, bool isDark) {
    final style = TextStyle(
      color: isDark ? Colors.white : Colors.black,
      fontWeight: FontWeight.w600,
      fontSize: 14,
    );

    if (info.showsSerialCount) {
      final count = info.serialCount > 0
          ? info.serialCount
          : info.lotIds.length;
      if (count == 0) return Text('-', style: style, textAlign: TextAlign.end);

      // The count opens the list of serial numbers (Odoo's *Serial Numbers*
      // smart button), so no separate button is needed beside it.
      return Tooltip(
        message: 'View',
        child: InkWell(
          onTap: info.hasLots ? _showSerials : null,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.format_list_bulleted_rounded,
                  size: 16,
                  color: MoDialogStyle.accent(isDark),
                ),
                const SizedBox(width: 6),
                Text('$count serial${count == 1 ? '' : 's'}', style: style),
              ],
            ),
          ),
        ),
      );
    }

    // 17/18 send the name with the record, so there is nothing to wait for.
    // On 19+ the names come from a read; until it lands show an ellipsis
    // rather than a bare id.
    final names = _lots.isNotEmpty
        ? _lots.map((lot) => lot.name).join(', ')
        : (info.lotName ?? '');
    return Text(
      names.isEmpty ? (_namesFailed ? 'Unavailable' : '…') : names,
      style: style,
      textAlign: TextAlign.end,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Future<void> _pick(MoLotInfo info, int moId) async {
    final bloc = context.read<MoFormBloc>();
    final result = await showLotPickerDialog(
      context,
      service: bloc.productionService,
      info: info,
    );
    if (result == null || bloc.isClosed) return;

    final lot = result.lot;
    bloc.add(
      lot != null
          ? SetProducingLot(moId, lotId: lot.id)
          : SetProducingLot(moId, newName: result.newName),
    );
  }

  /// Lists every serial number of a serial order (the *Serial Numbers* smart
  /// button on 19).
  void _showSerials() {
    final names = _lots.map((lot) => lot.name).toList();
    showDialog<void>(
      context: context,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return MoAlertDialog(
          title: 'Serial Numbers',
          subtitle: '${names.length} in total',
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.5,
            ),
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: names.length,
              itemBuilder: (context, index) => Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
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
                      color: MoDialogStyle.muted(isDark),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        names[index],
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: MoDialogStyle.text(isDark),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: MoDialogActions(
            cancelLabel: 'Close',
            actions: const [],
            onCancel: () => Navigator.of(context).pop(),
          ),
        );
      },
    );
  }
}

/// A compact labelled action — the filled one for the main step (*Generate*),
/// outlined for the alternatives (*Select*, *Mass Produce*). Slimmer than a
/// Material button so it sits in the field's row instead of under it.
class _ActionChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final String? tooltip;
  final bool primary;
  final bool isDark;
  final VoidCallback onPressed;

  const _ActionChip({
    required this.label,
    required this.isDark,
    required this.onPressed,
    this.icon,
    this.tooltip,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.primary;
    final foreground = primary ? Colors.white : accent;

    Widget chip = Material(
      color: primary ? accent : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: primary ? BorderSide.none : BorderSide(color: accent),
      ),
      child: InkWell(
        onTap: onPressed,
        customBorder: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: foreground),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (tooltip != null) chip = Tooltip(message: tooltip!, child: chip);
    return chip;
  }
}

/// A small round icon action (change, clear, view) that sits beside the value.
class _IconAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool isDark;
  final VoidCallback onPressed;

  const _IconAction({
    required this.icon,
    required this.tooltip,
    required this.isDark,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onPressed,
        radius: 20,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : const Color(0xffF3F4F6),
          ),
          child: Icon(
            icon,
            size: 17,
            color: isDark ? Colors.white70 : Colors.black54,
          ),
        ),
      ),
    );
  }
}
