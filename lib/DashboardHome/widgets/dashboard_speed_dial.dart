import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_speed_dial/flutter_speed_dial.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../BoM/pages/bom_detail_page.dart';
import '../../BoM/pages/bom_form_page.dart';
import '../../BoM/service/bom_service.dart';
import '../../MO/pages/MoList/pages/create_mo_page.dart';
import '../../WorkCenters/pages/work_center_detail_page.dart';
import '../../WorkCenters/pages/work_center_form_page.dart';
import '../../WorkCenters/pages/work_center_list_page.dart'
    show workCenterRoute;
import '../../WorkCenters/service/work_center_service.dart';
import '../../shared/widgets/snackbar.dart';
import '../model/dashboard_models.dart';

/// The dashboard's create button: one round button that fans out into
/// "Create Manufacturing Order", "Create Bill of Materials" and "Create Work
/// Center", the same speed dial the sales dashboard has.
///
/// A record made here is opened afterwards, as the lists do, and the dashboard
/// renews its numbers on its own when it comes back into view.
class DashboardSpeedDial extends StatefulWidget {
  /// Opens a list a work center's button leads to (see `DashboardLink`).
  final ValueChanged<DashboardLink> onOpen;

  const DashboardSpeedDial({super.key, required this.onOpen});

  @override
  State<DashboardSpeedDial> createState() => _DashboardSpeedDialState();
}

class _DashboardSpeedDialState extends State<DashboardSpeedDial> {
  final BomService _bomService = BomService();
  final WorkCenterService _workCenterService = WorkCenterService();

  // Null until the server has answered: nothing is hidden that it would allow.
  bool? _canManageBom;
  bool? _canManageWorkCenter;

  @override
  void initState() {
    super.initState();
    _loadCapabilities();
  }

  /// What the user may create. Best effort, as on the lists themselves.
  Future<void> _loadCapabilities() async {
    try {
      final capabilities = await _bomService.capabilities();
      if (mounted) setState(() => _canManageBom = capabilities.canManage);
    } catch (_) {
      // Left open: the form says so itself if the server refuses.
    }
    try {
      final capabilities = await _workCenterService.capabilities();
      if (mounted) {
        setState(() => _canManageWorkCenter = capabilities.canManage);
      }
    } catch (_) {
      // Same.
    }
  }

  Future<void> _createManufacturingOrder() async {
    final result = await Navigator.of(
      context,
    ).push<dynamic>(workCenterRoute(context, const CreateMOViewPage()));
    if (result == true && mounted) {
      CustomSnackbar.showSuccess(
        context,
        'Manufacturing Order created successfully!',
      );
    }
  }

  Future<void> _createBom() async {
    final result = await Navigator.of(context).push<BomSaveResult>(
      workCenterRoute(context, BomFormPage(service: _bomService)),
    );
    if (result == null || !mounted) return;

    CustomSnackbar.showSuccess(context, 'Bill of Materials created');
    // Lands on what was just made, as Odoo does after saving.
    await Navigator.of(context).push<bool>(
      workCenterRoute(
        context,
        BomDetailPage(bomId: result.id, service: _bomService),
      ),
    );
  }

  Future<void> _createWorkCenter() async {
    final result = await Navigator.of(context).push<WorkCenterSaveResult>(
      workCenterRoute(context, WorkCenterFormPage(service: _workCenterService)),
    );
    if (result == null || !mounted) return;

    CustomSnackbar.showSuccess(context, 'Work center created');
    await Navigator.of(context).push<bool>(
      workCenterRoute(
        context,
        WorkCenterDetailPage(
          workCenterId: result.id,
          service: _workCenterService,
          onOpenWorkOrders: widget.onOpen,
        ),
      ),
    );
  }

  SpeedDialChild _child({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return SpeedDialChild(
      child: Icon(
        icon,
        color: isDark ? Colors.white : theme.colorScheme.onPrimary,
        size: 20,
      ),
      backgroundColor: isDark ? Colors.grey[800] : theme.colorScheme.primary,
      elevation: 3,
      label: label,
      labelStyle: TextStyle(
        color: isDark ? Colors.white : theme.colorScheme.onSurface,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      labelBackgroundColor: isDark
          ? Colors.grey[800]
          : theme.colorScheme.surface,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return SpeedDial(
      animatedIcon: AnimatedIcons.menu_close,
      animatedIconTheme: const IconThemeData(size: 22, color: Colors.white),
      spacing: 8,
      spaceBetweenChildren: 8,
      closeManually: false,
      useRotationAnimation: true,
      animationCurve: Curves.easeOutCubic,
      animationDuration: const Duration(milliseconds: 160),
      direction: SpeedDialDirection.up,
      onOpen: () => HapticFeedback.lightImpact(),
      onClose: () => HapticFeedback.selectionClick(),
      backgroundColor: theme.colorScheme.primary,
      foregroundColor: Colors.white,
      overlayColor: Colors.black,
      overlayOpacity: isDark ? 0.30 : 0.20,
      elevation: 4,
      tooltip: 'Create',
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      childPadding: const EdgeInsets.all(6),
      childMargin: const EdgeInsets.symmetric(horizontal: 8),
      heroTag: 'fab_speed_dial_dashboard',
      children: [
        _child(
          icon: HugeIcons.strokeRoundedFactory02,
          label: 'Create Manufacturing Order',
          onTap: _createManufacturingOrder,
        ),
        if (_canManageBom != false)
          _child(
            icon: HugeIcons.strokeRoundedFileManagement,
            label: 'Create Bill of Materials',
            onTap: _createBom,
          ),
        if (_canManageWorkCenter != false)
          _child(
            icon: HugeIcons.strokeRoundedWorkflowSquare10,
            label: 'Create Work Center',
            onTap: _createWorkCenter,
          ),
      ],
    );
  }
}
