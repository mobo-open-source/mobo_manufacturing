import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../core/providers/motion_provider.dart';
import '../../core/security/app_lock.dart';
import '../../shared/utils/odoo_error.dart';
import '../../shared/widgets/confirmation_dialog_widget.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/saving_overlay.dart';
import '../../shared/widgets/snackbar.dart';
import '../model/bom_models.dart';
import '../service/bom_overview_service.dart';
import '../service/bom_payload.dart';
import '../service/bom_schema.dart';
import '../service/bom_service.dart';
import '../widgets/bom_card.dart';
import '../widgets/bom_fields.dart';
import '../widgets/bom_sections.dart';
import '../widgets/bom_shimmer.dart';
import '../widgets/bom_state_view.dart';
import 'bom_form_page.dart';
import '../../shared/widgets/safe_scaffold.dart';

/// Saves a downloaded PDF where the user chooses and returns where it went, or
/// null when they cancelled.
typedef BomPdfSaver =
    Future<String?> Function({
      required String fileName,
      required Uint8List bytes,
    });

/// The save dialog of the device, as the manufacturing order's *Download PDF*
/// uses it.
Future<String?> saveBomPdf({
  required String fileName,
  required Uint8List bytes,
}) => AppLock.errand(
  () => FilePicker.platform.saveFile(
    dialogTitle: 'Save PDF',
    fileName: fileName,
    bytes: bytes,
    type: FileType.custom,
    allowedExtensions: const ['pdf'],
  ),
);

/// One bill of materials, read-only: its header, components, operations,
/// by-products and production settings — the same sections Odoo's form shows.
///
/// Loads on opening with a skeleton, shows why and offers *Retry* when it
/// cannot (and retries by itself when the device is back online), and refreshes
/// by pulling down. Everyone can *Download Overview* — Odoo's BoM Overview as a
/// PDF — and users in `mrp.group_mrp_manager` also get *Edit*, *Duplicate*,
/// *Archive* and *Delete*.
///
/// Pops with `true` when anything on the server changed, so the list behind it
/// knows to refresh.
class BomDetailPage extends StatefulWidget {
  final int bomId;

  /// Replaces the default service in tests.
  final BomService? service;

  /// Downloads the overview; replaced in tests.
  final BomOverviewService? overview;

  /// Saves the downloaded file; replaced in tests.
  final BomPdfSaver? savePdf;

  const BomDetailPage({
    super.key,
    required this.bomId,
    this.service,
    this.overview,
    this.savePdf,
  });

  @override
  State<BomDetailPage> createState() => _BomDetailPageState();
}

enum _Phase { loading, loaded, failed }

class _BomDetailPageState extends State<BomDetailPage> {
  late final BomService _service = widget.service ?? BomService();
  late final BomOverviewService _overview =
      widget.overview ?? BomOverviewService();

  _Phase _phase = _Phase.loading;
  String _error = '';
  BomDetail? _bom;
  BomSchema? _schema;
  BomCapabilities _capabilities = const BomCapabilities();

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
  /// skeleton — for a refresh after an edit, or a pull down.
  Future<void> _load({bool silent = false}) async {
    if (!silent || _bom == null) {
      setState(() => _phase = _Phase.loading);
    }

    try {
      // Started together, read one by one: `Future.wait` reports the first
      // failure itself (not wrapped), and the answers keep their own types.
      final detailRequest = _service.loadDetail(widget.bomId);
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
              'This bill of materials could not be found. It may have been '
              'deleted, or it belongs to a company that is not enabled.';
        });
        return;
      }

      final capabilities = await capabilitiesRequest;
      final schema = await schemaRequest;
      if (!mounted) return;

      setState(() {
        _bom = detail;
        _capabilities = capabilities;
        _schema = schema;
        _phase = _Phase.loaded;
      });
    } catch (error) {
      if (!mounted) return;
      final message = odooErrorMessage(
        error,
        fallback: 'Could not load the bill of materials. Please try again.',
      );
      if (silent && _bom != null) {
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

  Route<T> _route<T>(Widget page) {
    final reduceMotion = Provider.of<MotionProvider>(
      context,
      listen: false,
    ).reduceMotion;
    return PageRouteBuilder<T>(
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 300),
      reverseTransitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 300),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (reduceMotion) return child;
        return FadeTransition(opacity: animation, child: child);
      },
    );
  }

  Future<void> _edit() async {
    final result = await Navigator.of(context).push<BomSaveResult>(
      _route(BomFormPage(bomId: widget.bomId, service: _service)),
    );
    if (result == null || !mounted) return;

    _changed = true;
    CustomSnackbar.showSuccess(context, 'Bill of Materials updated');
    await _load(silent: true);
  }

  /// Runs a write behind the blocking overlay, and reports a failure in words.
  Future<bool> _run(
    String message,
    Future<void> Function() action, {
    bool changesData = true,
    String fallback = 'The change could not be saved. Please try again.',
    bool overlay = true,
  }) async {
    // Without the overlay the caller shows the wait itself (a dialog's
    // button loading).
    if (overlay) setState(() => _busy = message);
    try {
      await action();
      // A download writes nothing, so the list behind need not refresh.
      if (changesData) _changed = true;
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
      if (overlay && mounted) setState(() => _busy = null);
    }
  }

  /// Downloads Odoo's BoM Overview of this bill of materials as a PDF and
  /// saves it where the user chooses — like the manufacturing order's
  /// *Download PDF*.
  Future<void> _downloadOverview() async {
    final bom = _bom;
    if (bom == null) return;

    // The overview is made of the components, operations and by-products. With
    // none of them Odoo prints a page that only says "No data available".
    if (bom.components.isEmpty &&
        bom.operations.isEmpty &&
        bom.byproducts.isEmpty) {
      CustomSnackbar.showError(
        context,
        'This bill of materials has no components or operations, so there is '
        'nothing to show in its overview.',
      );
      return;
    }

    Uint8List? bytes;
    final done = await _run(
      'Preparing Overview',
      () async => bytes = await _overview.download(widget.bomId),
      changesData: false,
      fallback: 'Could not download the overview. Please try again.',
    );
    final pdf = bytes;
    if (!done || pdf == null || !mounted) return;

    try {
      final saveTo = widget.savePdf ?? saveBomPdf;
      final path = await saveTo(
        fileName: BomOverviewService.fileNameFor(bom.productName),
        bytes: pdf,
      );
      if (!mounted) return;
      // No answer means the save dialog was dismissed: nothing to report.
      if (path != null) CustomSnackbar.showSuccess(context, 'Overview saved');
    } catch (_) {
      if (mounted) {
        CustomSnackbar.showError(context, 'Could not save the overview.');
      }
    }
  }

  Future<void> _duplicate() async {
    int? copyId;
    final done = await _run('Duplicating', () async {
      copyId = await _service.duplicate(widget.bomId);
    });
    final copy = copyId;
    if (!done || copy == null || !mounted) return;

    CustomSnackbar.showSuccess(context, 'Bill of Materials duplicated');
    await Navigator.of(
      context,
    ).push<bool>(_route(BomDetailPage(bomId: copy, service: _service)));
  }

  Future<void> _toggleArchive() async {
    final bom = _bom;
    if (bom == null) return;

    if (bom.active) {
      final confirmed = await ConfirmationDialogWidget.show(
        context: context,
        title: 'Archive Bill of Materials?',
        subTitle:
            'It will no longer be offered for new manufacturing orders. You '
            'can unarchive it at any time.',
        negativeButtonText: 'Cancel',
        positiveButtonText: 'Archive',
      );
      if (confirmed != true || !mounted) return;
    }

    final done = await _run(
      bom.active ? 'Archiving' : 'Unarchiving',
      () => bom.active
          ? _service.archive(widget.bomId)
          : _service.unarchive(widget.bomId),
    );
    if (!done || !mounted) return;

    CustomSnackbar.showSuccess(
      context,
      bom.active ? 'Bill of Materials archived' : 'Bill of Materials restored',
    );
    await _load(silent: true);
  }

  /// Deletes in the confirmation dialog itself: its Delete button loads
  /// until Odoo has answered, with no wait dialog over the screen.
  Future<void> _delete() async {
    final done = await ConfirmationDialogWidget.show(
      context: context,
      title: 'Delete Bill of Materials?',
      subTitle: 'This cannot be undone.',
      negativeButtonText: 'Cancel',
      positiveButtonText: 'Delete',
      busyLabel: 'Deleting...',
      onConfirm: () =>
          _run('Deleting', () => _service.delete(widget.bomId), overlay: false),
    );
    if (done != true || !mounted) return;

    CustomSnackbar.showSuccess(context, 'Bill of Materials deleted');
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
              'Bill of Materials',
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
    final bom = _bom;
    if (_phase != _Phase.loaded || bom == null) return const [];
    final canManage = _capabilities.canManage;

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
      if (canManage)
        IconButton(
          onPressed: _edit,
          tooltip: 'Edit Bill of Materials',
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
          // Reading the overview needs no right to change anything.
          PopupMenuItem(
            value: 'overview',
            child: menuItem(
              HugeIcons.strokeRoundedFileDownload,
              'Download Overview',
            ),
          ),
          if (canManage) ...[
            PopupMenuItem(
              value: 'duplicate',
              child: menuItem(HugeIcons.strokeRoundedCopy01, 'Duplicate'),
            ),
            PopupMenuItem(
              value: 'archive',
              child: menuItem(
                HugeIcons.strokeRoundedArchive02,
                bom.active ? 'Archive' : 'Unarchive',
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
        ],
        onSelected: (value) {
          switch (value) {
            case 'overview':
              _downloadOverview();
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
        final bom = _bom;
        if (bom == null) return const BomFormShimmer();
        return RefreshIndicator(
          onRefresh: () => _load(silent: true),
          child: _content(bom, isDark),
        );
    }
  }

  Widget _content(BomDetail bom, bool isDark) {
    final showOperations =
        bomShowsOperations(bom.type) &&
        (_capabilities.hasRoutings || bom.operations.isNotEmpty);
    final showByproducts =
        bomShowsByproducts(bom.type) &&
        (_capabilities.hasByproducts || bom.byproducts.isNotEmpty);

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          _headerCard(bom, isDark),
          const SizedBox(height: 8),
          if (_showsSettings(bom)) ...[
            const SizedBox(height: 16),
            _settingsCard(bom),
          ],
          // The manufacturing order's own look: pill tabs over one card.
          const SizedBox(height: 8),
          BomTabsCard(
            tabs: [
              BomTab(
                label: 'Components',
                content: BomComponentsTab(components: bom.components),
              ),
              if (showOperations)
                BomTab(
                  label: 'Operations',
                  content: BomOperationsTab(operations: bom.operations),
                ),
              if (showByproducts)
                BomTab(
                  label: 'By-products',
                  content: BomByproductsTab(byproducts: bom.byproducts),
                ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _headerCard(BomDetail bom, bool isDark) {
    final quantity = [
      formatQuantity(bom.quantity),
      if (bom.uomName.isNotEmpty) bom.uomName,
    ].join(' ');

    return BomSectionCard(
      title: bom.productName.isEmpty ? 'Bill of Materials' : bom.productName,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!bom.active) ...[
            const BomChip(label: 'Archived', color: Colors.red),
            const SizedBox(width: 6),
          ],
          BomChip(label: bomTypeLabel(bom.type), color: bomTypeColor(bom.type)),
        ],
      ),
      dividedTitle: true,
      dividedBodyTop: 4,
      child: Column(
        children: [
          BomValueRow('Reference', bom.code),
          BomValueRow('Quantity', quantity),
          if (bom.variantName.isNotEmpty)
            BomValueRow('Variant', bom.variantName),
          if (_capabilities.isMultiCompany || bom.companyName.isNotEmpty)
            BomValueRow(
              'Company',
              bom.companyName.isEmpty ? 'Visible to all' : bom.companyName,
            ),
        ],
      ),
    );
  }

  /// A kit has no production settings, but its operation dependencies and notes
  /// are still worth showing.
  bool _showsSettings(BomDetail bom) =>
      bomShowsProduction(bom.type) ||
      bom.allowOperationDependencies ||
      bom.note.isNotEmpty;

  Widget _settingsCard(BomDetail bom) {
    final production = bomShowsProduction(bom.type);
    final readiness = _schema?.readinessOptions ?? const <String, String>{};
    final consumption = _schema?.consumptionOptions ?? const <String, String>{};

    final currentConsumption = bom.consumption;

    String days(int value) => '$value day${value == 1 ? '' : 's'}';

    return BomSectionCard(
      title: 'Miscellaneous',
      dividedTitle: true,
      dividedBodyTop: 4,
      child: Column(
        children: [
          if (production &&
              (_capabilities.hasRoutings || bom.operations.isNotEmpty))
            BomValueRow(
              'Manufacturing Readiness',
              readiness[bom.readiness] ?? bom.readiness,
            ),
          if (production && currentConsumption != null)
            BomValueRow(
              'Flexible Consumption',
              consumption[currentConsumption] ?? currentConsumption,
            ),
          if (production)
            BomValueRow('Manufacturing Lead Time', days(bom.produceDelay)),
          if (production)
            BomValueRow('Days to Prepare MO', days(bom.daysToPrepare)),
          if (production && bom.pickingTypeName.isNotEmpty)
            BomValueRow('Operation Type', bom.pickingTypeName),
          if (bom.enableBatchSize && bomShowsBatch(bom.type))
            BomValueRow(
              'Batch Size',
              [
                formatQuantity(bom.batchSize),
                if (bom.uomName.isNotEmpty) bom.uomName,
              ].join(' '),
            ),
          if (bom.allowOperationDependencies)
            const BomValueRow('Custom Operation Dependencies', 'Yes'),
          if (bom.continuous && bomShowsBatch(bom.type))
            const BomValueRow('Continuous Production', 'Yes'),
          if (bom.note.isNotEmpty) BomValueRow('Additional Notes', bom.note),
        ],
      ),
    );
  }
}
