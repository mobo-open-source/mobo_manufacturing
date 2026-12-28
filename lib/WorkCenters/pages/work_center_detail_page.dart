import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../BoM/model/bom_models.dart' show formatQuantity;
import '../../BoM/widgets/bom_card.dart' show BomChip;
import '../../shared/widgets/mobo/mobo_theme.dart' show StatusColors;
import '../../BoM/widgets/bom_fields.dart';
import '../../BoM/widgets/bom_shimmer.dart';
import '../../BoM/widgets/bom_state_view.dart';
import '../../DashboardHome/model/dashboard_models.dart'
    show DashboardLink, DashboardTab;
import '../../globals.dart';
import '../../shared/utils/odoo_error.dart';
import '../../shared/widgets/confirmation_dialog_widget.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/saving_overlay.dart';
import '../../shared/widgets/snackbar.dart';
import '../model/work_center_models.dart';
import '../service/work_center_schema.dart';
import '../service/work_center_service.dart';
import '../widgets/work_center_card.dart';
import '../widgets/work_center_capacity_table.dart';
import 'work_center_form_page.dart';
import 'work_center_list_page.dart' show workCenterRoute;
import '../../shared/widgets/safe_scaffold.dart';

/// One work center, read-only: its status, work orders, last month's figures,
/// production and costing settings, product capacities and description — the
/// sections Odoo's form and overview card show.
///
/// Loads on opening with a placeholder, shows why and offers *Retry* when it
/// cannot (and retries by itself when the device is back online), and
/// refreshes by pulling down. Users in `mrp.group_mrp_manager` also get *Edit*,
/// *Duplicate*, *Archive* and *Delete*.
///
/// Pops with `true` when anything on the server changed, so the list behind it
/// knows to refresh.
class WorkCenterDetailPage extends StatefulWidget {
  final int workCenterId;

  /// Replaces the default service in tests.
  final WorkCenterService? service;

  /// Opens work orders on the dashboard that opened this screen; without it
  /// the screen has no button to them.
  final ValueChanged<DashboardLink>? onOpenWorkOrders;

  const WorkCenterDetailPage({
    super.key,
    required this.workCenterId,
    this.service,
    this.onOpenWorkOrders,
  });

  @override
  State<WorkCenterDetailPage> createState() => _WorkCenterDetailPageState();
}

enum _Phase { loading, loaded, failed }

class _WorkCenterDetailPageState extends State<WorkCenterDetailPage> {
  late final WorkCenterService _service = widget.service ?? WorkCenterService();

  _Phase _phase = _Phase.loading;
  String _error = '';
  WorkCenterDetail? _center;
  WorkCenterSchema? _schema;
  WorkCenterCapabilities _capabilities = const WorkCenterCapabilities();

  /// What a blocking write is doing, shown in the overlay; null when idle.
  String? _busy;

  /// Whether anything was written on the server since the page opened.
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Loads the record. [silent] keeps what is on screen instead of showing the
  /// placeholder — for a refresh after an edit, or a pull down.
  Future<void> _load({bool silent = false}) async {
    if (!silent || _center == null) {
      setState(() => _phase = _Phase.loading);
    }

    try {
      // Started together, read one by one: `Future.wait` reports the first
      // failure itself (not wrapped), and the answers keep their own types.
      final detailRequest = _service.loadDetail(widget.workCenterId);
      final capabilitiesRequest = _service.capabilities();
      final schemaRequest = _service.schema();
      await Future.wait<Object?>([
        detailRequest,
        capabilitiesRequest,
        schemaRequest,
      ]);
      if (!mounted) return;

      final detail = await detailRequest;
      if (detail == null) {
        setState(() {
          _phase = _Phase.failed;
          _error =
              'This work center could not be found. It may have been deleted, '
              'or it belongs to a company that is not enabled.';
        });
        return;
      }

      final capabilities = await capabilitiesRequest;
      final schema = await schemaRequest;
      if (!mounted) return;

      setState(() {
        _center = detail;
        _capabilities = capabilities;
        _schema = schema;
        _phase = _Phase.loaded;
      });
    } catch (error) {
      if (!mounted) return;
      final message = odooErrorMessage(
        error,
        fallback: 'Could not load the work center. Please try again.',
      );
      if (silent && _center != null) {
        // What is on screen is still good; only say that it is not fresh.
        CustomSnackbar.showError(context, message);
        return;
      }
      setState(() {
        _phase = _Phase.failed;
        _error = message;
      });
    }
  }

  Future<void> _edit() async {
    final result = await Navigator.of(context).push<WorkCenterSaveResult>(
      workCenterRoute(
        context,
        WorkCenterFormPage(
          workCenterId: widget.workCenterId,
          service: _service,
        ),
      ),
    );
    if (result == null || !mounted) return;

    _changed = true;
    CustomSnackbar.showSuccess(context, 'Work center updated');
    await _load(silent: true);
  }

  /// Runs a write behind the blocking overlay, and reports a failure in words.
  Future<bool> _run(
    String message,
    Future<void> Function() action, {
    String fallback = 'The change could not be saved. Please try again.',
  }) async {
    setState(() => _busy = message);
    try {
      await action();
      _changed = true;
      return true;
    } catch (error) {
      if (mounted) {
        CustomSnackbar.showError(
          context,
          odooErrorMessage(error, fallback: fallback),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _duplicate() async {
    int? copyId;
    final done = await _run('Duplicating', () async {
      copyId = await _service.duplicate(widget.workCenterId);
    });
    final copy = copyId;
    if (!done || copy == null || !mounted) return;

    CustomSnackbar.showSuccess(context, 'Work center duplicated');
    await Navigator.of(context).push<bool>(
      workCenterRoute(
        context,
        WorkCenterDetailPage(
          workCenterId: copy,
          service: _service,
          onOpenWorkOrders: widget.onOpenWorkOrders,
        ),
      ),
    );
  }

  Future<void> _toggleArchive() async {
    final center = _center;
    if (center == null) return;

    if (center.active) {
      final confirmed = await ConfirmationDialogWidget.show(
        context: context,
        title: 'Archive Work Center?',
        subTitle:
            'It will no longer be offered for new operations. You can '
            'unarchive it at any time.',
        negativeButtonText: 'Cancel',
        positiveButtonText: 'Archive',
      );
      if (confirmed != true || !mounted) return;
    }

    final done = await _run(
      center.active ? 'Archiving' : 'Unarchiving',
      () => center.active
          ? _service.archive(widget.workCenterId)
          : _service.unarchive(widget.workCenterId),
    );
    if (!done || !mounted) return;

    CustomSnackbar.showSuccess(
      context,
      center.active ? 'Work center archived' : 'Work center restored',
    );
    await _load(silent: true);
  }

  Future<void> _delete() async {
    final confirmed = await ConfirmationDialogWidget.show(
      context: context,
      title: 'Delete Work Center?',
      subTitle: 'This cannot be undone.',
      negativeButtonText: 'Cancel',
      positiveButtonText: 'Delete',
    );
    if (confirmed != true || !mounted) return;

    final done = await _run(
      'Deleting',
      () => _service.delete(widget.workCenterId),
    );
    if (!done || !mounted) return;

    CustomSnackbar.showSuccess(context, 'Work center deleted');
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      // Handled below so the result (did anything change?) reaches the list
      // whichever way the user goes back — arrow, system button or swipe.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _busy != null) return;
        Navigator.of(context).pop(_changed);
      },
      child: SavingOverlay(
        isSaving: _busy != null,
        message: _busy ?? '',
        child: SafeScaffold(
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          appBar: AppBar(
            elevation: 0,
            backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
            title: Text(
              'Work Center',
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
            actions: _actions(isDark),
          ),
          body: ConnectivityBanner(
            onReconnected: () {
              if (_phase == _Phase.failed) _load();
            },
            child: _body(isDark),
          ),
        ),
      ),
    );
  }

  List<Widget> _actions(bool isDark) {
    final center = _center;
    if (_phase != _Phase.loaded || center == null) return const [];
    if (!_capabilities.canManage) return const [];

    Widget menuItem(IconData icon, String label, {Color? color}) => Row(
      children: [
        Icon(
          icon,
          size: 20,
          color: color ?? (isDark ? Colors.white : Colors.black),
        ),
        const SizedBox(width: 12),
        // Shrinks rather than overflows the menu at a large text size.
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w500,
              color: color ?? (isDark ? Colors.white : Colors.black),
            ),
          ),
        ),
      ],
    );

    return [
      IconButton(
        onPressed: _edit,
        tooltip: 'Edit Work Center',
        icon: Icon(
          HugeIcons.strokeRoundedPencilEdit02,
          color: isDark ? Colors.white70 : Colors.black54,
        ),
      ),
      PopupMenuButton<String>(
        icon: Icon(
          Icons.more_vert,
          color: isDark ? Colors.grey[400] : Colors.grey[600],
          size: 20,
        ),
        position: PopupMenuPosition.under,
        color: isDark ? Colors.grey[900] : Colors.white,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'duplicate',
            child: menuItem(HugeIcons.strokeRoundedCopy01, 'Duplicate'),
          ),
          PopupMenuItem(
            value: 'archive',
            child: menuItem(
              HugeIcons.strokeRoundedArchive02,
              center.active ? 'Archive' : 'Unarchive',
            ),
          ),
          PopupMenuItem(
            value: 'delete',
            child: menuItem(
              HugeIcons.strokeRoundedDelete02,
              'Delete',
              color: Colors.red,
            ),
          ),
        ],
        onSelected: (value) {
          switch (value) {
            case 'duplicate':
              _duplicate();
            case 'archive':
              _toggleArchive();
            case 'delete':
              _delete();
          }
        },
      ),
    ];
  }

  Widget _body(bool isDark) {
    switch (_phase) {
      case _Phase.loading:
        return const BomFormShimmer();
      case _Phase.failed:
        return BomStateView.error(message: _error, onAction: _load);
      case _Phase.loaded:
        final center = _center;
        final schema = _schema;
        if (center == null || schema == null) return const BomFormShimmer();
        return RefreshIndicator(
          onRefresh: () => _load(silent: true),
          child: _content(center, schema, isDark),
        );
    }
  }

  Widget _content(
    WorkCenterDetail center,
    WorkCenterSchema schema,
    bool isDark,
  ) {
    final open = widget.onOpenWorkOrders;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _header(center, isDark),
        const SizedBox(height: 16),
        _ordersCard(center, open),
        const SizedBox(height: 16),
        _figuresCard(center, isDark),
        const SizedBox(height: 16),
        _generalCard(center, schema),
        if (schema.hasCapacities && center.capacities.isNotEmpty) ...[
          const SizedBox(height: 16),
          _capacitiesCard(center),
        ],
        if (center.note.isNotEmpty) ...[
          const SizedBox(height: 16),
          BomSectionCard(
            title: 'Description',
            child: Text(
              center.note,
              style: TextStyle(
                height: 1.4,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  // ───────────────────────────── header ─────────────────────────────

  Widget _header(WorkCenterDetail center, bool isDark) {
    return BomSectionCard(
      title: center.name,
      trailing: center.active
          ? null
          : const BomChip(label: 'Archived', color: StatusColors.red),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (center.code.isNotEmpty) ...[
            Text(
              center.code,
              style: TextStyle(
                color: isDark ? Colors.white60 : Colors.black54,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            center.state.description,
            style: TextStyle(
              color: isDark ? Colors.white60 : Colors.black54,
              fontSize: 13,
            ),
          ),
          if (center.tags.isNotEmpty) ...[
            const SizedBox(height: 12),
            _tagsRow(center, isDark),
          ],
        ],
      ),
    );
  }

  /// The tags as a label and value row — "Tags" on the left, the tags on the
  /// right — laid out like [BomValueRow].
  Widget _tagsRow(WorkCenterDetail center, bool isDark) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          flex: 5,
          child: Padding(
            // Lines the label up with the text of the first row of chips.
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              'Tags',
              style: TextStyle(
                color: isDark ? Colors.grey[400] : Colors.grey[600],
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Flexible(
          flex: 6,
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            runSpacing: 6,
            children: [for (final tag in center.tags) WorkCenterTagChip(tag)],
          ),
        ),
      ],
    );
  }

  // ─────────────────────── work orders and figures ───────────────────────

  Widget _ordersCard(
    WorkCenterDetail center,
    ValueChanged<DashboardLink>? open,
  ) {
    DashboardLink link(List<String> filters) => DashboardLink(
      DashboardTab.workOrders,
      filters: filters,
      workCenterId: center.id,
    );

    Widget row(String label, int count, List<String> filters) => InkWell(
      onTap: open == null || count == 0 ? null : () => open(link(filters)),
      borderRadius: BorderRadius.circular(8),
      child: BomValueRow(label, '$count'),
    );

    return BomSectionCard(
      title: 'Work Orders',
      badge: '${center.total}',
      child: Column(
        children: [
          row('To Launch', center.ready, const ['ready']),
          row('In Progress', center.inProgress, const ['progress']),
          row('Late', center.late, const ['late']),
          if (open != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton(
                key: const ValueKey('openWorkOrders'),
                onPressed: () => open(
                  link(
                    center.total > 0 ? const ['ready', 'progress'] : const [],
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: AppStyle.primaryColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text(
                  'WORK ORDERS',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Odoo's four stat buttons: what the last month says.
  Widget _figuresCard(WorkCenterDetail center, bool isDark) {
    Widget tile(String label, String value, {Color? color}) => Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: color ?? (isDark ? Colors.white : const Color(0xFF1A1A1A)),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
        ],
      ),
    );

    final belowTarget = center.oeeTarget > 0 && center.oee < center.oeeTarget;

    return BomSectionCard(
      title: 'Last Month',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tile(
            'OEE',
            '${center.oee.round()}%',
            color: center.oee > 0
                ? (belowTarget ? Colors.red : Colors.green)
                : null,
          ),
          tile('Blocked', '${formatWorkHours(center.blockedTime)} h'),
          tile('Load', formatWorkMinutes(center.load)),
          tile('Performance', '${center.performance.round()}%'),
        ],
      ),
    );
  }

  // ───────────────────────────── general ─────────────────────────────

  Widget _generalCard(WorkCenterDetail center, WorkCenterSchema schema) {
    return BomSectionCard(
      title: 'General Information',
      child: Column(
        children: [
          BomValueRow('Working Hours', center.calendarName),
          if (_capabilities.isMultiCompany || center.companyName.isNotEmpty)
            BomValueRow(
              'Company',
              center.companyName.isEmpty
                  ? 'Visible to all'
                  : center.companyName,
            ),
          BomValueRow(
            'Time Efficiency',
            '${formatQuantity(center.timeEfficiency)} %',
          ),
          if (schema.hasDefaultCapacity)
            BomValueRow(
              'Capacity',
              formatQuantity(center.defaultCapacity ?? 1),
            ),
          BomValueRow('OEE Target', '${formatQuantity(center.oeeTarget)} %'),
          BomValueRow(
            'Time before Production',
            formatWorkMinutes(center.timeStart),
          ),
          BomValueRow(
            'Time after Production',
            formatWorkMinutes(center.timeStop),
          ),
          BomValueRow('Cost per Hour', formatQuantity(center.costsHour)),
          if (schema.hasBarcode && center.barcode.isNotEmpty)
            BomValueRow('Barcode', center.barcode),
          if (center.alternatives.isNotEmpty)
            BomValueRow(
              'Alternative Work Centers',
              center.alternatives.map((a) => a.name).join(', '),
            ),
        ],
      ),
    );
  }

  Widget _capacitiesCard(WorkCenterDetail center) {
    return WorkCenterCapacityTable(capacities: center.capacities);
  }
}
