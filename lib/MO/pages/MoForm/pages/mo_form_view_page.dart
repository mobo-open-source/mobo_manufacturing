import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mobo_manufacturing_app/core/colors/app_colors.dart';
import '../../../../Rating/review_service.dart';
import '../../../../core/navigation/data_loss_warning_dialog.dart';
import '../../../../globals.dart';
import 'package:hive_ce/hive.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../BoM/widgets/bom_state_view.dart';
import '../../../../Dashboard/services/settings_storage_service.dart';
import '../../../services/mo_dates.dart';
import '../../../services/mo_display.dart';
import '../../../widgets/mo_page_error.dart';
import '../../../widgets/shimmer_form_loading.dart';
import '../../MoList/service/hive/models.dart';
import '../../MoList/service/mo_list_service.dart';
import '../bloc/mo_form/mo_form_bloc.dart';
import '../bloc/mo_form/mo_form_event.dart';
import '../bloc/mo_form/mo_form_state.dart';
import '../models/bom.dart';
import '../models/mo_work_order.dart';
import '../models/product.dart';
import '../models/stock_move.dart';
import '../models/user_model.dart';
import '../models/work_center.dart';
import '../models/unbuild_outcome.dart';
import '../../../../shared/quality/quality_checks_sheet.dart';
import '../widgets/mo_form/dialogs/mo_dialog_kit.dart';
import '../widgets/mo_form/dialogs/mo_quantity_dialog.dart';
import 'related_mo_page.dart';
import '../widgets/mo_form/mo_produce_bar.dart';
import '../../../../shared/widgets/mobo/mobo_loader.dart';
import '../../../../shared/navigation/app_page_route.dart';
import 'scraps_page.dart';
import 'unbuild_page.dart';
import '../service/app_lifecycle_service.dart';
import '../service/background_timer_service.dart';
import '../service/mo_form_service.dart';
import '../widgets/mo_form/detail_row_widget.dart';
import '../widgets/mo_form/dialogs/block_work_order_dialog.dart';
import '../widgets/mo_form/dialogs/produce_wizard_dialogs.dart';
import '../widgets/mo_form/dialogs/scrap_products_dialog.dart';
import '../widgets/mo_form/mo_lot_serial_section.dart';
import '../widgets/mo_form/pill_tab_bar.dart';
import '../widgets/mo_form/product_table_widget.dart';
import '../widgets/mo_form/smart_tabs_widget.dart';
import '../widgets/status_chip.dart';
import '../../../../shared/widgets/duration_picker_sheet.dart';
import '../../../../shared/widgets/mobo/mobo_theme.dart';
import '../../../../shared/widgets/confirmation_dialog_widget.dart';
import 'package:intl/intl.dart';
import '../../../../shared/models/odoo_wizard_action.dart';
import '../../../../shared/models/scrap_result.dart';
import '../../../../shared/widgets/edit_dropdown_field.dart';
import '../../../../shared/widgets/field_label.dart';
import '../../../../shared/utils/stable_order.dart';
import '../../../../shared/widgets/skeleton.dart';
import '../../../../shared/widgets/snackbar.dart';
import '../../../../shared/utils/odoo_error.dart';
import '../../../../shared/widgets/dialog_heading.dart';
import '../../../../shared/widgets/safe_scaffold.dart';

part 'mo_form_view_actions.dart';
part 'mo_form_view_work_orders.dart';

/// Main view page for displaying and editing Manufacturing Orders (MO).
///
/// This page shows detailed information about a manufacturing order,
/// allows editing core fields (when in draft), displays components (stock moves),
/// and manages work orders with start/pause/done functionality and real-time
/// duration tracking.
class MOFormViewPage extends StatefulWidget {
  final Map<String, dynamic> moItem;
  final Future<void> Function()? refreshMo;

  const MOFormViewPage({super.key, required this.moItem, this.refreshMo});

  @override
  State<MOFormViewPage> createState() => _MOFormViewPageState();
}

class _MOFormViewPageState extends State<MOFormViewPage>
    with WidgetsBindingObserver {
  /// How often the page checks the server, so a work order started, paused
  /// or finished somewhere else (Odoo's backend, a tablet), or any change to
  /// the order itself, is picked up while the page is open.
  static const _workOrderSyncInterval = Duration(seconds: 15);
  Timer? _workOrderSyncTimer;
  bool _isSyncingWorkOrders = false;

  /// The page's bloc. Created here rather than by the [BlocProvider] so the
  /// sync timer and the lifecycle observer, which live above that provider,
  /// can reach it.
  late final MoFormBloc _bloc;

  /// Becomes true once the first load has finished, however it ended. Until
  /// then the loading placeholders show; afterwards an action keeps the form
  /// on screen with a progress bar instead of swapping it for them.
  bool _initialLoadDone = false;
  bool _sawInitialLoading = false;

  int get _moId => int.parse(widget.moItem['id'].toString());

  bool enableManufacturingDeadline = true;
  bool enableOrderDeadline = true;
  bool showOverviewSmartTab = true;
  bool showProductMoveSmartTab = true;
  bool showTraceabilitySmartTab = true;
  String? editingField;
  List<dynamic> moItem = [];
  List<dynamic> scrapProduct = [];
  List<Bom> billOfMaterial = [];
  List<UserModel> users = [];
  List<Product> products = [];
  List<WorkCenter> workCenters = [];
  List<MoWorkOrder> workOrders = [];
  List<StockMove> moveProducts = [];
  int? updatedProduct;
  int? updatedBom;
  int? updatedUser;
  String? updatedQty;
  DateTime? updatedScheduleDate;
  DateTime? updatedEndDate;
  Set<int> blockedWorkOrderIds = {};
  bool isEditing = false;
  bool isWorkOrder = false;
  List<bool> isStartLoading = [];
  List<bool> isPauseLoading = [];
  List<bool> isDoneLoading = [];
  List<bool> isRealUpdate = [];
  String errorMessage = '';

  /// Guards against the scrap confirmation dialog being opened twice — the
  /// BLoC listener can fire again while the dialog is still on screen.
  bool _isScrapWarningVisible = false;

  /// Same guard for Odoo's *Insufficient Quantity To Unbuild* question.
  bool _isUnbuildWarningVisible = false;

  /// Same guard for the wizards Odoo raises while finishing the order
  /// (backorder, consumption, serial numbers). It is released only once the
  /// BLoC has dropped the pending wizard — resetting it when the dialog closes
  /// let a state emitted in between (the work-order timer ticks every second)
  /// open the same wizard a second time.
  bool _isProduceWizardVisible = false;

  /// Pristine copies taken when edit mode opens, so Discard can put back
  /// exactly what was on screen before. The edit widgets write straight into
  /// `moItem[0]` (and swap `billOfMaterial`/`moveProducts` when the product
  /// changes), so without these the "discarded" values stay on the detail view.
  List<dynamic>? _editSnapshot;
  List<Bom>? _bomSnapshot;
  List<StockMove>? _moveProductsSnapshot;

  /// The component lines as they were when edit mode opened (see
  /// [StockMove.lineSignature]). Adding, editing or removing a line writes to Odoo at
  /// once, so the header comparison in [_hasEditChanges] never sees it.
  List<String>? _linesSnapshot;

  /// The bloc lists this page last copied into [moItem] / [workOrders],
  /// compared by identity so only a genuinely new server load is copied.
  List<dynamic>? _syncedMoItem;
  List<MoWorkOrder>? _syncedWorkOrders;
  Map<MoFormSection, String>? _syncedLoadErrors;

  /// Why the work orders could not be read last time, by the bloc or by
  /// [_refreshWorkOrders]; null when they were. [workOrders] then holds what
  /// was read before.
  String? _workOrdersError;

  /// True between dispatching [UpdateManufacturingDetails] and the BLoC
  /// reporting the write finished. Used to leave edit mode only once the
  /// reload has actually landed — see the listener in [build].
  bool _isSaving = false;

  /// True while a Product / Bill of Material change is fetching its
  /// components, so the tabs show a placeholder and Save waits for the lookup.
  bool _isBomLoading = false;

  /// Identifies the latest lookup; an outdated one never clears
  /// [_isBomLoading] on behalf of a newer one.
  int _bomLoadSeq = 0;
  late BackgroundTimerService _timerService;
  StreamSubscription<Map<int, Duration>>? _durationSubscription;
  late AppLifecycleService _lifecycleService;

  /// Major version of the connected Odoo server, used to match server-side
  /// view differences. Notably Odoo 19 dropped the boolean "Consumed" column
  /// from the MO Components list. `0` until [_loadServerMajorVersion] resolves.
  int _serverMajorVersion = 0;

  // ────────────────────────────────────────────────────────────────
  // Lifecycle & Initialization
  // ────────────────────────────────────────────────────────────────

  /// Initializes timer service, lifecycle observer, and loads initial data
  @override
  void initState() {
    super.initState();
    _timerService = BackgroundTimerService();
    _timerService.initialize();

    _lifecycleService = AppLifecycleService(_timerService);
    _lifecycleService.startListening();

    _setupDurationListener();
    _loadServerMajorVersion();

    _bloc = MoFormBloc(
      context.read<MoFormService>(),
      context.read<SettingsStorageService>(),
    )..add(LoadMoFormData(_moId));
    _loadOnlineData();

    WidgetsBinding.instance.addObserver(this);
    _workOrderSyncTimer = Timer.periodic(
      _workOrderSyncInterval,
      (_) => _syncWithServer(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncWithServer();
  }

  /// Picks up what changed on the server while the page is open: the work
  /// orders (their timers), and the order itself when its fingerprint changed
  /// ([SyncMoFormIfChanged]). Not while editing, so a reload never overwrites
  /// what is being typed.
  void _syncWithServer() {
    if (!mounted || isEditing) return;
    _syncWorkOrdersWithServer();
    if (!_bloc.isClosed) _bloc.add(SyncMoFormIfChanged(_moId));
  }

  /// Pull-to-refresh: re-reads the whole order and waits for it.
  Future<void> _pullToRefresh() async {
    if (isEditing || _bloc.isClosed) return;
    final done = Completer<void>();
    _bloc.add(RefreshMoFormData(_moId, done: done));
    await done.future;
    if (!mounted) return;
    // Not left to [_syncFromBloc]: a reload that finds nothing new is no new
    // state, but it does settle an error [_refreshWorkOrders] left.
    setState(
      () => _workOrdersError = _bloc.state.loadErrors[MoFormSection.workOrders],
    );
  }

  /// The Retry buttons: loads the order again, and what its dialogs pick from.
  void _retryLoad() {
    if (!_bloc.isClosed) _bloc.add(LoadMoFormData(_moId));
  }

  /// Whether something on screen could not be refreshed, so it may no longer
  /// be true. A section with nothing to show says so itself, and scraps and
  /// unbuilds do on their own pages.
  bool _isOutOfDate(MoFormState state) {
    final errors = state.loadErrors;
    return (state.moItem.isNotEmpty &&
            errors.containsKey(MoFormSection.order)) ||
        (state.moveProducts.isNotEmpty &&
            errors.containsKey(MoFormSection.components)) ||
        (workOrders.isNotEmpty && _workOrdersError != null);
  }

  /// Re-reads the work orders in the background; [_applyWorkOrders] then starts
  /// or drops the timers to match the server.
  ///
  /// Skipped while editing, while a Start/Pause/Finish is in flight (its own
  /// refresh follows) and while a previous read is still running. A read that
  /// fails is ignored: the table stays as it is until the next one.
  Future<void> _syncWorkOrdersWithServer() async {
    if (!mounted || isEditing || _isSyncingWorkOrders || workOrders.isEmpty) {
      return;
    }
    final isBusy = [
      ...isStartLoading,
      ...isPauseLoading,
      ...isDoneLoading,
    ].any((loading) => loading);
    if (isBusy) return;
    final moId = int.tryParse(widget.moItem['id'].toString());
    if (moId == null) return;

    _isSyncingWorkOrders = true;
    try {
      final updated = await _bloc.moFormService.loadWorkOrders(moId);
      if (!mounted || isEditing) return;
      setState(() => _applyWorkOrders(updated));
    } catch (_) {
      // Best effort: the table stays as it is until the next try.
    } finally {
      _isSyncingWorkOrders = false;
    }
  }

  /// Reads the cached Odoo server version written at login and keeps just the
  /// major number, so version-specific view differences can be honoured.
  Future<void> _loadServerMajorVersion() async {
    final prefs = await SharedPreferences.getInstance();
    final version = prefs.getString('serverVersion') ?? '';
    final match = RegExp(r'\d+').firstMatch(version);
    final major = match == null ? 0 : int.tryParse(match.group(0)!) ?? 0;
    if (mounted && major != _serverMajorVersion) {
      setState(() => _serverMajorVersion = major);
    }
  }

  /// Sets up stream listener for real-time duration updates from background timer
  void _setupDurationListener() {
    _durationSubscription = _timerService.durationStream.listen((durations) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _workOrderSyncTimer?.cancel();
    _durationSubscription?.cancel();
    _lifecycleService.stopListening();
    _bloc.close();
    super.dispose();
  }

  /// Reloads work orders when dependencies change
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (moItem.isNotEmpty) {
      _refreshWorkOrders();
    }
  }

  // ────────────────────────────────────────────────────────────────
  // Data Loading & Refresh
  // ────────────────────────────────────────────────────────────────

  /// Refreshes the list of work orders for current MO from backend.
  ///
  /// Never throws: when they cannot be read, the ones on screen stay and
  /// [_workOrdersError] says why.
  Future<void> _refreshWorkOrders() async {
    final odooMoService = _bloc.moFormService;
    try {
      await odooMoService.initializeClient();
      final updatedWorkOrders = await odooMoService.loadWorkOrders(_moId);
      if (!mounted) return;
      setState(() => _applyWorkOrders(updatedWorkOrders));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _workOrdersError = odooErrorMessage(e, fallback: 'Please try again.');
        isRealUpdate = List.filled(workOrders.length, false);
      });
    }
  }

  /// Installs [list] as the work orders on screen, resizing the per-row
  /// loading flags to match. The number of work orders can change under the
  /// page (Confirm creates them, a detail edit can replace them), and a flag
  /// list shorter than [workOrders] throws when the table indexes into it.
  void _applyWorkOrders(List<MoWorkOrder> list) {
    List<bool> resized(List<bool> flags) => List<bool>.generate(
      list.length,
      (i) => i < flags.length ? flags[i] : false,
    );
    // Odoo orders work orders by fields that Start/Pause/Finish change
    // (`leave_id`, `date_start`), so a reload after pressing a button used to
    // put the work order just acted on somewhere else in the list. Keep the
    // order the user is looking at; the first load keeps the server's.
    workOrders = keepOrder(workOrders, list, (workOrder) => workOrder.id);
    _timerService.syncWithServer(list);
    isStartLoading = resized(isStartLoading);
    isPauseLoading = resized(isPauseLoading);
    isDoneLoading = resized(isDoneLoading);
    isRealUpdate = List.filled(list.length, false);
    _workOrdersError = null;
  }

  /// Copies what the bloc just loaded from the server into the page-level
  /// [moItem] and [workOrders] that the detail panel, the status chip and the
  /// work-order table read.
  ///
  /// Those copies are loaded once when the page opens and used to be refreshed
  /// only after a details edit, so Produce All, Confirm, Cancel, Unbuild and
  /// scraps changed the order on the server (and the bloc's component lines)
  /// while the panel kept showing the old state, dates and availability.
  /// Skipped while editing so a reload cannot overwrite what is being typed.
  void _syncFromBloc(MoFormState state) {
    if (isEditing || state.isLoading) return;
    final moChanged =
        state.moItem.isNotEmpty && !identical(state.moItem, _syncedMoItem);
    final workOrdersChanged =
        state.moItem.isNotEmpty &&
        !identical(state.workOrders, _syncedWorkOrders);
    final errorsChanged = !identical(state.loadErrors, _syncedLoadErrors);
    if (!moChanged && !workOrdersChanged && !errorsChanged) return;
    _syncedMoItem = state.moItem;
    _syncedWorkOrders = state.workOrders;
    _syncedLoadErrors = state.loadErrors;
    setState(() {
      if (moChanged) moItem = _cloneMoItem(state.moItem);
      if (workOrdersChanged) _applyWorkOrders(state.workOrders);
      if (workOrdersChanged || errorsChanged) {
        _workOrdersError = state.loadErrors[MoFormSection.workOrders];
      }
    });
  }

  /// Loads what the edit mode picks from: products, the product's bills of
  /// materials, users and work centers — from the device's cache when it has
  /// them.
  ///
  /// The order itself and its work orders come from the bloc (see
  /// [_syncFromBloc]); this used to read them a second time, in parallel with
  /// the bloc, which only slowed the first load down.
  Future<void> _loadOnlineData() async {
    try {
      final productBox = await Hive.openBox<HiveProduct>('products');
      final bomBox = await Hive.openBox<HiveBom>('bom');
      final userBox = await Hive.openBox<HiveUserModel>('users');
      final workCenterBox = await Hive.openBox<HiveWorkCenter>('workCenters');
      final odooService = MoFormService();
      await odooService.initializeClient();
      final template = widget.moItem['product_tmpl_id'];
      final productTmplId = template is List && template.isNotEmpty
          ? template.first
          : null;
      if (productTmplId is int) {
        billOfMaterial = await odooService.loadBomId(productTmplId);
      }

      if (productBox.isNotEmpty &&
          bomBox.isNotEmpty &&
          userBox.isNotEmpty &&
          workCenterBox.isNotEmpty) {
        products = productBox.values
            .map((hiveP) => Product(id: hiveP.id, name: hiveP.name))
            .toList();
        users = userBox.values
            .map((hiveU) => UserModel(id: hiveU.id, name: hiveU.name))
            .toList();
        workCenters = workCenterBox.values
            .map((hiveW) => WorkCenter(id: hiveW.id, name: hiveW.name))
            .toList();
      } else {
        final fetchedProducts = await odooService.loadProducts();
        final fetchedBoms = productTmplId is int
            ? await odooService.loadBomId(productTmplId)
            : <Bom>[];
        final fetchedUsers = await odooService.loadUsers();
        final fetchedWorkCenters = await odooService.loadWorkCenters();

        await productBox.clear();
        await productBox.addAll(
          fetchedProducts.map((p) => HiveProduct(id: p.id, name: p.name)),
        );
        await bomBox.clear();
        await bomBox.addAll(
          fetchedBoms.map((b) => HiveBom(id: b.id, name: b.name)),
        );
        await userBox.clear();
        await userBox.addAll(
          fetchedUsers.map((u) => HiveUserModel(id: u.id, name: u.name)),
        );
        await workCenterBox.clear();
        await workCenterBox.addAll(
          fetchedWorkCenters.map((w) => HiveWorkCenter(id: w.id, name: w.name)),
        );

        products = fetchedProducts;
        billOfMaterial = fetchedBoms;
        users = fetchedUsers;
        workCenters = fetchedWorkCenters;
      }
    } catch (e) {
      // Only edit mode needs these; the order itself is loaded (and its
      // errors reported) by the bloc.
      if (!mounted) return;
      setState(() {
        errorMessage = odooErrorMessage(
          e,
          fallback:
              'Could not load this manufacturing order. Please try again.',
        );
      });
    }
  }

  /// Opens the wizard Odoo asked for after *Mark as Done* / *Generate*.
  ///
  /// The answer goes back to the BLoC, which reloads the order and shows
  /// whatever Odoo wants next (another wizard, an error, or the finished MO).
  Future<void> _openProduceWizard(
    BuildContext context,
    OdooWizardAction action,
  ) {
    return showProduceWizard(
      context,
      bloc: context.read<MoFormBloc>(),
      moId: int.parse(widget.moItem['id'].toString()),
      action: action,
    );
  }

  /// Asks the user to confirm a scrap that exceeds the quantity on hand.
  ///
  /// Mirrors the `stock.warn.insufficient.qty.scrap` wizard: the scrap record
  /// already exists in draft, confirming pushes it through, cancelling leaves
  /// it to be validated later from the Scrap screen.
  Future<void> _showInsufficientScrapDialog(
    BuildContext context,
    InsufficientScrapWarning warning,
  ) async {
    if (_isScrapWarningVisible) return;
    _isScrapWarningVisible = true;

    final bloc = context.read<MoFormBloc>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: MoboTheme.surface(isDark),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: EdgeInsets.zero,
        title: DialogHeading(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: Text(
            warning.productName.isEmpty
                ? 'Insufficient Quantity To Scrap'
                : '${warning.productName}: Insufficient Quantity To Scrap',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
        ),
        content: Text(
          warning.message,
          style: TextStyle(color: isDark ? Colors.white70 : Colors.black87),
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppStyle.primaryColor,
                    backgroundColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    side: BorderSide(color: AppStyle.primaryColor),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    'Discard',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppStyle.primaryColor,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppStyle.primaryColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Confirm',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    _isScrapWarningVisible = false;

    if (confirmed == true) {
      bloc.add(
        ConfirmInsufficientScrap(
          warning,
          int.parse(widget.moItem['id'].toString()),
        ),
      );
    } else {
      bloc.add(DismissInsufficientScrap(warning));
    }
  }

  // ────────────────────────────────────────────────────────────────
  // UI Building Helpers
  // ────────────────────────────────────────────────────────────────

  /// Returns the first BOM from the list or null if empty
  /// Used for auto-selecting BOM when product changes
  Bom? _autoSelectBom(List<Bom> boms) {
    if (boms.isEmpty) return null;
    return boms.first;
  }

  /// Accent colour for an MO state.
  Color _moStatusColor(String status) => moStateColor(status);

  /// Human-readable label for an MO state.
  String _moStatusLabel(String status) {
    if (status.isEmpty) return 'Unknown';
    switch (status.toLowerCase()) {
      case 'draft':
        return 'Draft';
      case 'confirmed':
        return 'Confirmed';
      case 'progress':
        return 'In Progress';
      case 'to_close':
        return 'To Close';
      case 'done':
        return 'Done';
      case 'cancel':
        return 'Cancelled';
      default:
        return status.toUpperCase();
    }
  }

  /// The pill itself — shared by the status card and the Manufacturing
  /// Details header so both always read the same.
  Widget _buildStatusCapsule(String status) {
    final statusColor = _moStatusColor(status);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        _moStatusLabel(status),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: statusColor,
        ),
      ),
    );
  }

  /// Shows confirmation dialog when user tries to leave with unsaved changes
  Future<bool> _showUnsavedChangesDialog(context) async {
    final result = await DataLossWarningDialog.show(
      context: context,
      title: 'Discard Changes?',
      message: 'You have unsaved changes. Do you want to discard them?',
      confirmText: 'Discard',
      cancelText: 'Keep Editing',
    );
    return result ?? false;
  }

  // ────────────────────────────────────────────────────────────────
  // Edit-mode validation
  // ────────────────────────────────────────────────────────────────

  /// Validation for the required Product field.
  ///
  /// Odoo reports an unset many2one as `false`, so an empty product can arrive
  /// as `false`, `null`, or a pair whose id is `false`.
  String? get _productError {
    if (moItem.isEmpty) return null;
    if (updatedProduct != null) return null;

    final product = moItem[0]['product_id'];
    final hasProduct =
        product is List &&
        product.isNotEmpty &&
        product[0] != null &&
        product[0] != false;
    return hasProduct ? null : 'Product is required';
  }

  /// Validation for the required Quantity field.
  String? get _quantityError {
    if (moItem.isEmpty) return null;

    final showProduce = moItem[0]['show_produce'] == true;
    final raw =
        updatedQty ??
        (showProduce ? moItem[0]['qty_produced'] : moItem[0]['product_qty'])
            ?.toString();

    if (raw == null || raw.trim().isEmpty) return 'Quantity is required';
    final qty = num.tryParse(raw.trim());
    if (qty == null) return 'Enter a valid quantity';
    if (qty <= 0) return 'Quantity must be greater than 0';
    return null;
  }

  /// Whether the edit form currently satisfies every required field.
  bool get _isEditFormValid => _productError == null && _quantityError == null;

  /// Whether any editable field actually differs from [_editSnapshot] — the
  /// values [_beginEditing] captured the moment edit mode was entered.
  ///
  /// The edit widgets write straight into `moItem[0]` as the user picks/types
  /// (see `onProductChanged`/`onQtyChanged` etc.), so comparing the live
  /// `moItem[0]` against that frozen snapshot is the true "did anything
  /// change" check — not just "did an onChanged callback fire", which would
  /// count re-typing the same quantity as a change.
  bool get _hasEditChanges {
    final snapshot = _editSnapshot;
    if (snapshot == null || snapshot.isEmpty || moItem.isEmpty) return false;

    final original = snapshot[0] as Map<String, dynamic>;
    final current = moItem[0] as Map<String, dynamic>;

    // Many2one fields arrive as `[id, name]` or `false` — compare by id so a
    // field that round-trips to the same record doesn't read as changed.
    bool differs(String key) {
      final o = original[key];
      final c = current[key];
      if (o is List || c is List) {
        final oId = o is List && o.isNotEmpty ? o[0] : null;
        final cId = c is List && c.isNotEmpty ? c[0] : null;
        return oId != cId;
      }
      return o?.toString() != c?.toString();
    }

    return differs('product_id') ||
        differs('bom_id') ||
        differs('user_id') ||
        differs('product_qty') ||
        differs('qty_produced') ||
        differs('date_start') ||
        differs('date_finished');
  }

  /// Whether a component line was added, changed or removed since edit mode
  /// opened. Those are already saved on the server, so they enable Save but
  /// do not ask to discard on the way out — discarding cannot undo them.
  bool get _hasLineChanges {
    final snapshot = _linesSnapshot;
    if (!isEditing || snapshot == null) return false;
    return !listEquals(
      StockMove.lineSignature(_bloc.state.moveProducts),
      snapshot,
    );
  }

  /// Whether Save has anything to save: an edited field or a changed line.
  bool get _hasPendingChanges => _hasEditChanges || _hasLineChanges;

  /// Every current validation message, combined for the disabled Save
  /// button's tap-through explanation (see the `GestureDetector` wrapping it
  /// below). The Product/Quantity rows already show these inline, but that
  /// row can be scrolled off-screen while the button — pinned to the bottom
  /// bar — stays visible and, being disabled, otherwise gives no feedback at
  /// all when tapped.
  String? get _editFormErrorSummary {
    final errors = [
      if (_productError != null) _productError!,
      if (_quantityError != null) _quantityError!,
    ];
    if (errors.isNotEmpty) return errors.join(' • ');
    if (!_hasPendingChanges) return 'Change something before saving';
    return null;
  }

  /// Copies the MO list one level deep.
  ///
  /// The edit widgets assign into `moItem[0]['product_id']` & friends, so the
  /// row maps must be fresh instances — otherwise a "copy" still shares the
  /// same maps and the edits leak into both the snapshot and the BLoC's state.
  List<dynamic> _cloneMoItem(List<dynamic> source) {
    return source
        .map((row) => row is Map ? Map<String, dynamic>.from(row) : row)
        .toList();
  }

  /// Clears the pending-edit overrides that the Save payload is built from.
  void _clearEditOverrides() {
    updatedProduct = null;
    updatedBom = null;
    updatedUser = null;
    updatedQty = null;
    updatedScheduleDate = null;
    updatedEndDate = null;
  }

  /// Enters edit mode, snapshotting everything the edit widgets can overwrite.
  void _beginEditing() {
    setState(() {
      _editSnapshot = _cloneMoItem(moItem);
      _bomSnapshot = List<Bom>.from(billOfMaterial);
      _moveProductsSnapshot = List<StockMove>.from(moveProducts);
      _linesSnapshot = StockMove.lineSignature(_bloc.state.moveProducts);
      _clearEditOverrides();
      isEditing = true;
    });
  }

  /// Leaves edit mode and rolls the form back to the snapshot taken by
  /// [_beginEditing], so discarded edits never reach the detail view.
  void _discardEdits() {
    setState(() {
      if (_editSnapshot != null) moItem = _editSnapshot!;
      if (_bomSnapshot != null) billOfMaterial = _bomSnapshot!;
      if (_moveProductsSnapshot != null) moveProducts = _moveProductsSnapshot!;
      _editSnapshot = null;
      _bomSnapshot = null;
      _moveProductsSnapshot = null;
      _linesSnapshot = null;
      _clearEditOverrides();
      // Abandon any lookup still in flight along with the edits it belonged to.
      _bomLoadSeq++;
      _isBomLoading = false;
      isEditing = false;
    });
  }

  // ────────────────────────────────────────────────────────────────
  // Main Build Method
  // ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final isDark = theme.brightness == Brightness.dark;

    // A `PopScope` that only holds the page while editing: `WillPopScope`
    // held it always, which switched off the iOS back swipe on this page.
    return PopScope(
      canPop: !isEditing,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) {
          // Back from the order: the list shows what was changed in it.
          widget.refreshMo?.call();
          return;
        }
        // Nothing to lose — leave edit mode straight away instead of asking
        // the user to confirm discarding changes that don't exist.
        if (!_hasEditChanges) {
          _discardEdits();
          return;
        }
        final discard = await _showUnsavedChangesDialog(context);
        if (discard) _discardEdits();
      },
      child: BlocProvider<MoFormBloc>.value(
        value: _bloc,
        child: BlocConsumer<MoFormBloc, MoFormState>(
          listener: (context, state) {
            if (state.isLoading) {
              _sawInitialLoading = true;
            } else if (_sawInitialLoading && !_initialLoadDone) {
              setState(() => _initialLoadDone = true);
            }
            // Settle a save only once the BLoC has written AND reloaded the
            // MO. Reading it ourselves right after dispatching used to race
            // the write, so the detail view came back showing pre-edit values.
            if (_isSaving && !state.isLoading) {
              _isSaving = false;
              if (state.errorMessage.isEmpty) {
                setState(() {
                  moItem = _cloneMoItem(state.moItem);
                  moveProducts = [];
                  _editSnapshot = null;
                  _bomSnapshot = null;
                  _moveProductsSnapshot = null;
                  _linesSnapshot = null;
                  _clearEditOverrides();
                  isEditing = false;
                });
                _refreshWorkOrders();
              }
              // On failure we stay in edit mode so the entered values survive
              // for a retry; the snackbar below explains what went wrong.
            }
            _syncFromBloc(state);
            if (state.errorMessage.isNotEmpty) {
              CustomSnackbar.showError(context, state.errorMessage);
              // Consume the error so it is not re-shown on the next rebuild.
              context.read<MoFormBloc>().add(const ClearMoFormError());
            }
            if (state.successMessage.isNotEmpty) {
              CustomSnackbar.showSuccess(context, state.successMessage);
              // Consume it so it is not re-shown on the next rebuild.
              context.read<MoFormBloc>().add(const ClearMoFormSuccess());
            }
            final warning = state.pendingScrapWarning;
            if (warning != null) {
              _showInsufficientScrapDialog(context, warning);
            }
            if (state.ordersToOpen.isNotEmpty) {
              final ids = state.ordersToOpen;
              _bloc.add(const OrdersOpened());
              _openOrders(context, ids);
            }
            final unbuildWarning = state.pendingUnbuildWarning;
            if (unbuildWarning != null) {
              _showInsufficientUnbuildDialog(context, unbuildWarning);
            }
            final produceWizard = state.pendingProduceWizard;
            if (produceWizard == null) {
              _isProduceWizardVisible = false;
            } else if (!_isProduceWizardVisible) {
              _isProduceWizardVisible = true;
              _openProduceWizard(context, produceWizard);
            }
          },
          builder: (context, state) {
            String currentState =
                state.moItem.isNotEmpty && state.moItem[0]['state'] != null
                ? state.moItem[0]['state'].toString().toUpperCase()
                : (moItem.isNotEmpty && moItem[0]['state'] != null
                      ? moItem[0]['state'].toString().toUpperCase()
                      : 'DRAFT');
            final moFormBloc = context.read<MoFormBloc>();
            final isDraft =
                state.moItem.isNotEmpty && state.moItem[0]['state'] == 'draft';
            final isDone =
                state.moItem.isNotEmpty && state.moItem[0]['state'] == 'done';
            final isCancelled =
                state.moItem.isNotEmpty && state.moItem[0]['state'] == 'cancel';

            return DefaultTabController(
              length: 2,
              child: SafeScaffold(
                backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
                appBar: AppBar(
                  elevation: 0,
                  backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
                  surfaceTintColor: Colors.transparent,
                  leading: IconButton(
                    icon: Icon(
                      HugeIcons.strokeRoundedArrowLeft01,
                      color: isDark ? Colors.white : Colors.black,
                      size: 28,
                    ),
                    onPressed: () async {
                      if (isEditing) {
                        if (!_hasEditChanges) {
                          _discardEdits();
                          return;
                        }
                        final discard = await _showUnsavedChangesDialog(
                          context,
                        );
                        if (discard) _discardEdits();
                        return;
                      }
                      // The list is refreshed by the PopScope above.
                      Navigator.of(context).pop();
                    },
                  ),
                  titleSpacing: 0,
                  title: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Odoo's priority star, in front of the name as on its
                      // form; tapping it stars or unstars the order.
                      if (!isEditing && state.moItem.isNotEmpty)
                        _buildPriorityStar(state, isDark),
                      Flexible(
                        child: Text(
                          isEditing
                              ? 'Edit ${widget.moItem['name'] ?? 'Manufacturing Order'}'
                              : (widget.moItem['name'] ??
                                    'Manufacturing Order'),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    if (!isEditing) ...[
                      if (isDraft) ...[
                        IconButton(
                          // Nothing to edit until the MO has finished loading.
                          onPressed: state.isLoading ? null : _beginEditing,
                          tooltip: 'Edit Manufacture',
                          icon: Icon(
                            HugeIcons.strokeRoundedPencilEdit02,
                            color: isDark ? Colors.white70 : Colors.black54,
                          ),
                        ),
                      ],
                      if (!isCancelled ||
                          smartTabActions(state).isNotEmpty) ...[
                        PopupMenuButton<String>(
                          // Its actions (Confirm, Cancel, Produce, Scrap…) act
                          // on the loaded MO, so keep it shut while the
                          // shimmer is showing, or it could not be loaded.
                          enabled: !state.isLoading && state.moItem.isNotEmpty,
                          icon: Icon(
                            Icons.more_vert,
                            color: state.isLoading || state.moItem.isEmpty
                                ? (isDark ? Colors.grey[700] : Colors.black26)
                                : (isDark ? Colors.grey[400] : Colors.black),
                            size: 20,
                          ),
                          position: PopupMenuPosition.under,
                          color: isDark ? Colors.grey[900] : Colors.white,
                          elevation: 8,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          itemBuilder: (context) {
                            List<PopupMenuEntry<String>> items = [];

                            if (isDraft) {
                              items.addAll([
                                PopupMenuItem(
                                  value: 'confirm',
                                  child: Row(
                                    children: [
                                      Icon(
                                        HugeIcons
                                            .strokeRoundedCheckmarkCircle01,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black54,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        "Confirm",
                                        style: TextStyle(
                                          fontWeight: FontWeight.w500,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'cancel',
                                  child: Row(
                                    children: [
                                      Icon(
                                        HugeIcons.strokeRoundedCancelCircle,
                                        size: 20,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black54,
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        "Cancel",
                                        style: TextStyle(
                                          fontWeight: FontWeight.w500,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ]);
                            }

                            // Odoo shows Plan/Unplan on any live MO that has
                            // work orders; Plan once, Unplan once it is planned.
                            final hasWorkOrders =
                                state.moItem.isNotEmpty &&
                                (state.moItem[0]['workorder_ids'] is List) &&
                                (state.moItem[0]['workorder_ids'] as List)
                                    .isNotEmpty;
                            if (!isCancelled && !isDone && hasWorkOrders) {
                              final isPlanned =
                                  state.moItem[0]['is_planned'] == true;
                              items.add(
                                PopupMenuItem(
                                  value: isPlanned ? 'unplan' : 'plan',
                                  child: Row(
                                    children: [
                                      Icon(
                                        HugeIcons.strokeRoundedCalendar03,
                                        size: 20,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black54,
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        isPlanned ? "Unplan" : "Plan",
                                        style: TextStyle(
                                          fontWeight: FontWeight.w500,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }

                            if (!isCancelled && !isDraft) {
                              if (!isDone) {
                                // Produce / Produce All are the bottom
                                // bar, as Odoo's header buttons.
                                items.addAll([
                                  PopupMenuItem(
                                    value: 'cancel',
                                    child: Row(
                                      children: [
                                        Icon(
                                          HugeIcons.strokeRoundedCancelCircle,
                                          size: 20,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black54,
                                        ),
                                        const SizedBox(width: 12),
                                        Text(
                                          "Cancel",
                                          style: TextStyle(
                                            fontWeight: FontWeight.w500,
                                            color: isDark
                                                ? Colors.white
                                                : Colors.black,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ]);
                              }

                              if (isDone) {
                                items.add(
                                  PopupMenuItem(
                                    value: 'unbuild',
                                    child: Row(
                                      children: [
                                        Icon(
                                          HugeIcons
                                              .strokeRoundedPackageOutOfStock,
                                          size: 20,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black54,
                                        ),
                                        const SizedBox(width: 12),
                                        Text(
                                          "Unbuild",
                                          style: TextStyle(
                                            fontWeight: FontWeight.w500,
                                            color: isDark
                                                ? Colors.white
                                                : Colors.black,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }

                              items.add(
                                PopupMenuItem(
                                  value: 'scrap',
                                  child: Row(
                                    children: [
                                      Icon(
                                        HugeIcons.strokeRoundedDelete02,
                                        size: 20,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        "Scrap",
                                        style: TextStyle(
                                          fontWeight: FontWeight.w500,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }

                            // The order's related pages (Unbuilds, Scraps,
                            // Overview, …) follow its own actions, set apart
                            // by a divider.
                            final smartTabs = smartTabActions(state);
                            if (items.isNotEmpty && smartTabs.isNotEmpty) {
                              items.add(const PopupMenuDivider());
                            }
                            for (final tab in smartTabs) {
                              items.add(
                                PopupMenuItem(
                                  value: tab.value,
                                  child: Row(
                                    children: [
                                      Icon(
                                        tab.icon,
                                        size: 20,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black54,
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        tab.label,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w500,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }

                            return items;
                          },
                          onSelected: (value) {
                            if (value.startsWith(SmartTabAction.valuePrefix)) {
                              // These pages are built from the lists.
                              final missing = _missingSection(state, const [
                                MoFormSection.components,
                                MoFormSection.workOrders,
                              ]);
                              if (missing != null) {
                                CustomSnackbar.showError(context, missing);
                                return;
                              }
                              for (final tab in smartTabActions(state)) {
                                if (tab.value == value) {
                                  openSmartTab(context, tab);
                                  break;
                                }
                              }
                              return;
                            }
                            switch (value) {
                              case 'confirm':
                                context.read<MoFormBloc>().add(
                                  ConfirmMo(moItem),
                                );
                                ReviewService().trackSignificantEvent();
                                Future.delayed(const Duration(seconds: 3), () {
                                  if (!context.mounted) return;
                                  ReviewService().checkAndShowRating(context);
                                });
                                break;
                              case 'plan':
                                context.read<MoFormBloc>().add(PlanMo(moItem));
                                break;
                              case 'unplan':
                                context.read<MoFormBloc>().add(
                                  UnplanMo(moItem),
                                );
                                break;
                              case 'cancel':
                                _confirmCancel(moItem);
                                break;
                              case 'unbuild':
                                _showUnbuildDialog(context, state);
                                break;
                              case 'scrap':
                                final missing = _missingSection(state, const [
                                  MoFormSection.scrapProducts,
                                ]);
                                if (missing != null) {
                                  CustomSnackbar.showError(context, missing);
                                  break;
                                }
                                showDialog(
                                  context: context,
                                  builder: (context) => ScrapProductsDialog(
                                    productScrap: state.productScrap,
                                    onScrap:
                                        (
                                          productId,
                                          quantity,
                                          replenishQty,
                                          lotId,
                                        ) => moFormBloc.addAndWait(
                                          ScrapMo({
                                            'product_id': productId,
                                            'scrap_qty': quantity,
                                            'should_replenish': replenishQty,
                                            'production_id': moItem[0]['id'],
                                            // Odoo requires lot_id for
                                            // tracked products.
                                            if (lotId != null) 'lot_id': lotId,
                                          }),
                                        ),
                                  ),
                                );
                                break;
                            }
                          },
                        ),
                      ],
                    ],
                  ],
                ),
                // The placeholders only until the order is first in. After that
                // an action (Produce, Unbuild, a work order button…) keeps the
                // form on screen under a progress bar, instead of blanking it
                // for as long as the server takes.
                body:
                    state.moItem.isEmpty &&
                        (!_initialLoadDone || state.isLoading)
                    ? Container(
                        width: double.infinity,
                        color: isDark
                            ? const Color(0xFF121212)
                            : const Color(0xFFF8FAFB),
                        child: const LoadingFormShimmer(itemCount: 6),
                      )
                    // The order itself could not be loaded: an empty form
                    // would read as an order with nothing in it.
                    : state.moItem.isEmpty &&
                          state.loadErrors.containsKey(MoFormSection.order)
                    ? BomStateView.error(
                        title: MoFormSection.order.loadFailedTitle,
                        message: state.loadErrors[MoFormSection.order]!,
                        onAction: _retryLoad,
                      )
                    : SafeArea(
                        top: false,
                        child: Stack(
                          children: [
                            AbsorbPointer(
                              absorbing: state.isLoading,
                              child: RefreshIndicator(
                                color: AppColors.primary,
                                onRefresh: _pullToRefresh,
                                // Only the page itself, not the tables
                                // scrolling inside it, and not while editing.
                                notificationPredicate: (notification) =>
                                    !isEditing && notification.depth == 0,
                                child: ScrollConfiguration(
                                  behavior: ScrollConfiguration.of(context)
                                      .copyWith(
                                        physics: const ClampingScrollPhysics(),
                                        overscroll: false,
                                      ),
                                  child: SingleChildScrollView(
                                    // Pullable even when the order fits the screen.
                                    physics:
                                        const AlwaysScrollableScrollPhysics(
                                          parent: ClampingScrollPhysics(),
                                        ),
                                    child: Builder(
                                      builder: (context) => Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          if (!isEditing && _isOutOfDate(state))
                                            MoOutOfDateNotice(
                                              onRetry: _retryLoad,
                                            ),
                                          Container(
                                            margin: const EdgeInsets.fromLTRB(
                                              16,
                                              16,
                                              16,
                                              8,
                                            ),
                                            padding: const EdgeInsets.all(16),
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? Colors.grey[850]
                                                  : Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: isDark
                                                      ? Colors.black.withValues(
                                                          alpha: 0.18,
                                                        )
                                                      : Colors.black.withValues(
                                                          alpha: 0.06,
                                                        ),
                                                  blurRadius: 12,
                                                  offset: const Offset(0, 4),
                                                ),
                                              ],
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        'Manufacturing Details',
                                                        style: TextStyle(
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          fontSize: 18,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    _buildStatusCapsule(
                                                      currentState,
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 12),
                                                // Edge to edge: out through
                                                // the card's 16px padding.
                                                SizedBox(
                                                  height: 1,
                                                  child: LayoutBuilder(
                                                    builder: (context, box) =>
                                                        OverflowBox(
                                                          minWidth:
                                                              box.maxWidth + 32,
                                                          maxWidth:
                                                              box.maxWidth + 32,
                                                          child: Divider(
                                                            height: 1,
                                                            color: isDark
                                                                ? Colors
                                                                      .grey[700]
                                                                : Colors
                                                                      .grey[200],
                                                          ),
                                                        ),
                                                  ),
                                                ),
                                                const SizedBox(height: 8),
                                                if (moItem.isNotEmpty) ...[
                                                  DetailRowWidget(
                                                    label: 'Product',
                                                    value:
                                                        moItem[0]['product_id']
                                                            is List
                                                        ? (moItem[0]['product_id'][1]
                                                                  ?.toString() ??
                                                              '-')
                                                        : '-',
                                                    isEditable:
                                                        moItem.isNotEmpty &&
                                                        moItem[0]['state'] !=
                                                            'done' &&
                                                        moItem[0]['state'] !=
                                                            'cancel',
                                                    isEditing: isEditing,
                                                    isRequired: true,
                                                    errorText: _productError,
                                                    moItem: moItem[0],
                                                    billOfMaterial:
                                                        billOfMaterial,
                                                    products: products,
                                                    users: users,
                                                    onEditTapped: () {
                                                      setState(
                                                        () => editingField =
                                                            'Product',
                                                      );
                                                    },
                                                    onProductChanged: (value) async {
                                                      if (!mounted) return;
                                                      final newUpdatedProduct =
                                                          value?['id'];
                                                      final seq = ++_bomLoadSeq;
                                                      if (newUpdatedProduct ==
                                                          null) {
                                                        // Cleared — drop the product
                                                        // and everything derived from
                                                        // it, so the required-field
                                                        // check sees the empty state
                                                        // instead of the stale pick.
                                                        setState(() {
                                                          _isBomLoading = false;
                                                          updatedProduct = null;
                                                          updatedBom = null;
                                                          moItem[0]['product_id'] =
                                                              null;
                                                          moItem[0]['bom_id'] =
                                                              null;
                                                          moveProducts = [];
                                                        });
                                                        return;
                                                      }
                                                      setState(
                                                        () => _isBomLoading =
                                                            true,
                                                      );
                                                      try {
                                                        final odooService =
                                                            MoFormService();
                                                        await odooService
                                                            .initializeClient();
                                                        final tmplId = await odooService
                                                            .loadProductTemplateId(
                                                              newUpdatedProduct,
                                                            );

                                                        final newBoms =
                                                            await odooService
                                                                .loadBomId(
                                                                  tmplId,
                                                                );

                                                        int? newUpdatedBom;
                                                        List<dynamic>
                                                        newBomIdField = [
                                                          false,
                                                          '-',
                                                        ];
                                                        List<StockMove>
                                                        newMoveProducts = [];
                                                        if (newBoms
                                                            .isNotEmpty) {
                                                          final autoBom =
                                                              _autoSelectBom(
                                                                newBoms,
                                                              );
                                                          newUpdatedBom =
                                                              autoBom!.id;
                                                          newMoveProducts =
                                                              await odooService
                                                                  .loadBomLine(
                                                                    newUpdatedBom,
                                                                  );
                                                          newBomIdField = [
                                                            autoBom.id,
                                                            autoBom.name,
                                                          ];
                                                        }

                                                        if (!mounted) return;
                                                        setState(() {
                                                          updatedProduct =
                                                              newUpdatedProduct;
                                                          moItem[0]['product_id'] =
                                                              [
                                                                value?['id'],
                                                                value?['name'],
                                                              ];
                                                          updatedBom =
                                                              newUpdatedBom;
                                                          moItem[0]['bom_id'] =
                                                              newBomIdField;
                                                          moveProducts =
                                                              newMoveProducts;
                                                          billOfMaterial =
                                                              newBoms;
                                                        });
                                                      } finally {
                                                        if (mounted &&
                                                            seq ==
                                                                _bomLoadSeq) {
                                                          setState(
                                                            () =>
                                                                _isBomLoading =
                                                                    false,
                                                          );
                                                        }
                                                      }
                                                    },
                                                  ),
                                                  DetailRowWidget(
                                                    label: 'Quantity',
                                                    value:
                                                        moCanProduce(moItem[0])
                                                        ? '${moProducingText(moItem[0])} To Produce'
                                                        : moItem[0]['show_produce'] ==
                                                              true
                                                        ? '${moItem[0]['qty_produced'] ?? 0} / ${moQuantityText(moItem[0]['product_qty'], moItem[0])} To Produce'
                                                        : moQuantityText(
                                                            moItem[0]['product_qty'],
                                                            moItem[0],
                                                          ),
                                                    isEditable:
                                                        moItem.isNotEmpty &&
                                                        moItem[0]['state'] !=
                                                            'done' &&
                                                        moItem[0]['state'] !=
                                                            'cancel',
                                                    isEditing: isEditing,
                                                    isRequired: true,
                                                    errorText: _quantityError,
                                                    moItem: moItem[0],
                                                    billOfMaterial:
                                                        billOfMaterial,
                                                    products: products,
                                                    users: users,
                                                    onEditTapped: () {
                                                      setState(
                                                        () => editingField =
                                                            'Quantity',
                                                      );
                                                    },
                                                    onQtyChanged: (newValue) {
                                                      setState(() {
                                                        updatedQty = newValue;
                                                        // Mirror into whichever field
                                                        // the row is showing — writing
                                                        // qty_produced while the row
                                                        // renders product_qty left the
                                                        // display frozen mid-typing.
                                                        final key =
                                                            moItem[0]['show_produce'] ==
                                                                true
                                                            ? 'qty_produced'
                                                            : 'product_qty';
                                                        moItem[0][key] =
                                                            num.tryParse(
                                                              newValue.trim(),
                                                            ) ??
                                                            0;
                                                      });
                                                    },
                                                  ),
                                                  DetailRowWidget(
                                                    label: 'Bill of Material',
                                                    value:
                                                        moItem[0]['bom_id']
                                                            is List
                                                        ? moItem[0]['bom_id'][1]
                                                              .toString()
                                                        : '-',
                                                    isEditable:
                                                        moItem.isNotEmpty &&
                                                        moItem[0]['state'] !=
                                                            'done' &&
                                                        moItem[0]['state'] !=
                                                            'cancel',
                                                    isEditing: isEditing,
                                                    moItem: moItem[0],
                                                    billOfMaterial:
                                                        billOfMaterial,
                                                    products: products,
                                                    users: users,
                                                    onEditTapped: () {
                                                      setState(
                                                        () => editingField =
                                                            'Bill of Material',
                                                      );
                                                    },
                                                    onBomChanged: (value) async {
                                                      final seq = ++_bomLoadSeq;
                                                      final newBomId =
                                                          value?['id'];
                                                      setState(() {
                                                        updatedBom = newBomId;
                                                        moItem[0]['bom_id'] = [
                                                          value?['id'],
                                                          value?['name'],
                                                        ];
                                                        _isBomLoading =
                                                            newBomId != null;
                                                      });
                                                      if (newBomId is! int) {
                                                        return;
                                                      }
                                                      try {
                                                        final odooMoService =
                                                            MoListService();
                                                        await odooMoService
                                                            .initializeClient();

                                                        await odooMoService
                                                            .loadBomComponents(
                                                              newBomId,
                                                            );
                                                        await odooMoService
                                                            .loadBomHeader(
                                                              newBomId,
                                                            );
                                                      } finally {
                                                        if (mounted &&
                                                            seq ==
                                                                _bomLoadSeq) {
                                                          setState(
                                                            () =>
                                                                _isBomLoading =
                                                                    false,
                                                          );
                                                        }
                                                      }
                                                    },
                                                  ),
                                                  // Lot/Serial Number sits right after the
                                                  // Bill of Material, where Odoo's form has it.
                                                  if (!isEditing &&
                                                      state.moItem.isNotEmpty &&
                                                      state.moItem.first is Map)
                                                    MoLotSerialSection(
                                                      mo:
                                                          state.moItem.first
                                                              as Map,
                                                      isBusy: state.isLotBusy,
                                                    ),
                                                  if (enableOrderDeadline)
                                                    DetailRowWidget(
                                                      label: 'Scheduled Date',
                                                      lastDate:
                                                          latestScheduledDate(
                                                            _endDay(),
                                                          ),
                                                      value: _formatDate(
                                                        moItem[0]['date_start'],
                                                      ),
                                                      isEditable:
                                                          moItem.isNotEmpty &&
                                                          moItem[0]['state'] !=
                                                              'done' &&
                                                          moItem[0]['state'] !=
                                                              'cancel',
                                                      isEditing: isEditing,
                                                      moItem: moItem[0],
                                                      billOfMaterial:
                                                          billOfMaterial,
                                                      products: products,
                                                      users: users,
                                                      onEditTapped: () {
                                                        setState(
                                                          () => editingField =
                                                              'Scheduled Date',
                                                        );
                                                      },
                                                      onScheduleDateChanged: (pickedDate) {
                                                        final normalizedDate =
                                                            DateTime(
                                                              pickedDate.year,
                                                              pickedDate.month,
                                                              pickedDate.day,
                                                              0,
                                                              0,
                                                              0,
                                                            );
                                                        setState(() {
                                                          updatedScheduleDate =
                                                              normalizedDate;
                                                          moItem[0]['date_start'] =
                                                              DateFormat(
                                                                'yyyy-MM-dd HH:mm:ss',
                                                              ).format(
                                                                pickedDate,
                                                              );
                                                        });
                                                      },
                                                    ),
                                                  if (enableManufacturingDeadline)
                                                    DetailRowWidget(
                                                      label: 'End Date',
                                                      firstDate:
                                                          earliestEndDate(
                                                            _scheduledDay(),
                                                          ),
                                                      value: _formatDate(
                                                        moItem[0]['date_finished'],
                                                      ),
                                                      isEditable:
                                                          moItem.isNotEmpty &&
                                                          moItem[0]['state'] !=
                                                              'done' &&
                                                          moItem[0]['state'] !=
                                                              'cancel',
                                                      isEditing: isEditing,
                                                      moItem: moItem[0],
                                                      billOfMaterial:
                                                          billOfMaterial,
                                                      products: products,
                                                      users: users,
                                                      onEditTapped: () {
                                                        setState(
                                                          () => editingField =
                                                              'End',
                                                        );
                                                      },
                                                      onEndDateChanged: (pickedDate) {
                                                        final normalizedDate =
                                                            DateTime(
                                                              pickedDate.year,
                                                              pickedDate.month,
                                                              pickedDate.day,
                                                              0,
                                                              0,
                                                              0,
                                                            );
                                                        setState(() {
                                                          updatedEndDate =
                                                              normalizedDate;
                                                          moItem[0]['date_finished'] =
                                                              DateFormat(
                                                                'yyyy-MM-dd HH:mm:ss',
                                                              ).format(
                                                                pickedDate,
                                                              );
                                                        });
                                                      },
                                                    ),
                                                  // Odoo's own text ("Available", "Not Available", "Exp
                                                  // 12/03/2026" when a child MO or a receipt is due), and
                                                  // only where Odoo shows it: confirmed and in-progress
                                                  // orders. A done order has none, which used to read as
                                                  // "Not Available".
                                                  if (moComponentStatus(
                                                        moItem[0],
                                                      )
                                                      case final status?)
                                                    DetailRowWidget(
                                                      label: 'Component Status',
                                                      value: status.text,
                                                      valueColor:
                                                          _availabilityColor(
                                                            status.tone,
                                                          ),
                                                      isEditable: false,
                                                      isEditing: false,
                                                      moItem: moItem[0],
                                                      billOfMaterial:
                                                          billOfMaterial,
                                                      products: products,
                                                      users: users,
                                                    ),
                                                  DetailRowWidget(
                                                    label: 'Responsible',
                                                    value:
                                                        moItem[0]['user_id']
                                                            is List
                                                        ? (moItem[0]['user_id'][1]
                                                                  ?.toString() ??
                                                              '-')
                                                        : '-',
                                                    isEditable:
                                                        moItem.isNotEmpty &&
                                                        moItem[0]['state'] !=
                                                            'done' &&
                                                        moItem[0]['state'] !=
                                                            'cancel',
                                                    isEditing: isEditing,
                                                    moItem: moItem[0],
                                                    billOfMaterial:
                                                        billOfMaterial,
                                                    products: products,
                                                    users: users,
                                                    onEditTapped: () {
                                                      setState(
                                                        () => editingField =
                                                            'Responsible',
                                                      );
                                                    },
                                                    onUserChanged: (value) {
                                                      setState(() {
                                                        updatedUser =
                                                            value?['id'];
                                                        moItem[0]['user_id'] = [
                                                          value?['id'],
                                                          value?['name'],
                                                        ];
                                                      });
                                                    },
                                                  ),
                                                  // Where the order came from: a sale
                                                  // order, a reordering rule, or the MO
                                                  // it is a component of (Odoo's
                                                  // *Source*).
                                                  if (!isEditing &&
                                                      moSource(
                                                        moItem[0],
                                                      ).isNotEmpty)
                                                    DetailRowWidget(
                                                      label: 'Source',
                                                      value: moSource(
                                                        moItem[0],
                                                      ),
                                                      isEditable: false,
                                                      isEditing: false,
                                                      moItem: moItem[0],
                                                      billOfMaterial:
                                                          billOfMaterial,
                                                      products: products,
                                                      users: users,
                                                    ),
                                                ] else
                                                  Text(
                                                    'No Manufacturing Order data available',
                                                    style: TextStyle(
                                                      color: isDark
                                                          ? Colors.white70
                                                          : Colors.grey[600]!,
                                                      fontSize: 14,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          // Odoo's links at the top of the order:
                                          // Child MO, Source MO, Backorders,
                                          // Unbuilds, Scraps.
                                          if (!isEditing &&
                                              moItem.isNotEmpty &&
                                              moItem[0] is Map)
                                            _buildRelatedLinks(
                                              context,
                                              state,
                                              moItem[0] as Map,
                                              isDark,
                                            ),
                                          // Tabs and their content share one card and
                                          // scroll with the page, matching the Create MO
                                          // screen. 8 top + the card's 8 bottom margin
                                          // = 16 above, 8 + the next card's 8 = 16 below.
                                          const Padding(
                                            padding: EdgeInsets.fromLTRB(
                                              16,
                                              8,
                                              16,
                                              8,
                                            ),
                                            child: PillTabBar(
                                              tabs: [
                                                'Components',
                                                'Work Orders',
                                              ],
                                            ),
                                          ),

                                          Container(
                                            margin: const EdgeInsets.fromLTRB(
                                              16,
                                              8,
                                              16,
                                              16,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? Colors.grey[850]
                                                  : Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: isDark
                                                      ? Colors.black.withValues(
                                                          alpha: 0.18,
                                                        )
                                                      : Colors.black.withValues(
                                                          alpha: 0.06,
                                                        ),
                                                  blurRadius: 12,
                                                  offset: const Offset(0, 4),
                                                ),
                                              ],
                                            ),
                                            child: Padding(
                                              padding: const EdgeInsets.all(
                                                3.0,
                                              ),
                                              child: Column(
                                                children: [
                                                  SizedBox(
                                                    height: 300,
                                                    // One solid slab while a Product /
                                                    // Bill of Material change loads its
                                                    // components.
                                                    child: _isBomLoading
                                                        ? const SkeletonCard(
                                                            radius: 14,
                                                            height: 300,
                                                          )
                                                        : TabBarView(
                                                            // Tabs change only when tapped; a
                                                            // horizontal swipe (e.g. while
                                                            // scrolling a wide table) must not
                                                            // flip to the other tab.
                                                            physics:
                                                                const NeverScrollableScrollPhysics(),
                                                            children: [
                                                              ProductTableWidget(
                                                                // While a BOM swap is pending, preview
                                                                // its lines on top of the saved ones.
                                                                moveProducts:
                                                                    updatedBom !=
                                                                            null &&
                                                                        moveProducts
                                                                            .isNotEmpty
                                                                    ? mergeWithoutDuplicates(
                                                                        state
                                                                            .moveProducts,
                                                                        moveProducts,
                                                                      )
                                                                    : state
                                                                          .moveProducts,
                                                                isDraft:
                                                                    state
                                                                        .moItem
                                                                        .isNotEmpty &&
                                                                    state.moItem[0]['state'] ==
                                                                        'draft',
                                                                isDone:
                                                                    state
                                                                        .moItem
                                                                        .isNotEmpty &&
                                                                    state.moItem[0]['state'] ==
                                                                        'done',
                                                                isCancel:
                                                                    state
                                                                        .moItem
                                                                        .isNotEmpty &&
                                                                    state.moItem[0]['state'] ==
                                                                        'cancel',
                                                                products: state
                                                                    .products,
                                                                serverMajorVersion:
                                                                    _serverMajorVersion,
                                                                onProductTapped:
                                                                    (
                                                                      product,
                                                                      index,
                                                                    ) {
                                                                      context
                                                                          .read<
                                                                            MoFormBloc
                                                                          >()
                                                                          .add(
                                                                            UpdateEditingField(
                                                                              'ProductLine',
                                                                            ),
                                                                          );
                                                                    },
                                                                onAddProductLine: () {
                                                                  context
                                                                      .read<
                                                                        MoFormBloc
                                                                      >()
                                                                      .add(
                                                                        UpdateEditingField(
                                                                          'AddProductLine',
                                                                        ),
                                                                      );
                                                                },
                                                                loadError:
                                                                    state
                                                                        .loadErrors[MoFormSection
                                                                        .components],
                                                                onRetry:
                                                                    _retryLoad,
                                                                onConsumeUpdated:
                                                                    (
                                                                      productMoveId,
                                                                      picked,
                                                                    ) {
                                                                      context
                                                                          .read<
                                                                            MoFormBloc
                                                                          >()
                                                                          .add(
                                                                            UpdateConsume(
                                                                              productMoveId,
                                                                              picked,
                                                                            ),
                                                                          );
                                                                    },
                                                              ),
                                                              _workOrderTable(
                                                                context
                                                                    .read<
                                                                      MoFormBloc
                                                                    >(),
                                                                isDraft,
                                                                isCancelled,
                                                                isDone,
                                                              ),
                                                            ],
                                                          ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (state.isLoading)
                              const Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: LinearProgressIndicator(
                                  minHeight: 2,
                                  color: AppColors.primary,
                                  backgroundColor: Colors.transparent,
                                ),
                              ),
                          ],
                        ),
                      ),
                bottomNavigationBar: isEditing
                    ? Padding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          8,
                          16,
                          MediaQuery.of(context).padding.bottom + 12,
                        ),
                        child: SizedBox(
                          width: double.infinity,
                          // The button's own onPressed is null while
                          // required fields are missing or nothing has
                          // actually been edited, so a plain tap on it fires
                          // nothing at all — this wrapper catches that tap
                          // (disabled Material buttons don't claim it) and
                          // explains why, since the inline errors on the
                          // Product/Quantity rows above can be scrolled out
                          // of view while this button, pinned to the bottom
                          // bar, stays visible.
                          child: GestureDetector(
                            onTap:
                                ((!_isEditFormValid || !_hasPendingChanges) &&
                                    !_isBomLoading &&
                                    !_isSaving &&
                                    !state.isLoading)
                                ? () => CustomSnackbar.showError(
                                    context,
                                    _editFormErrorSummary ??
                                        'Please fill in the required fields',
                                  )
                                : null,
                            child: ElevatedButton.icon(
                              // Disabled until every required field is filled,
                              // at least one field has actually changed, and
                              // while a save is already in flight so the same
                              // write can't be dispatched twice.
                              onPressed:
                                  (!_isEditFormValid ||
                                      !_hasPendingChanges ||
                                      _isBomLoading ||
                                      _isSaving ||
                                      state.isLoading)
                                  ? null
                                  : () async {
                                      final bool showProduce =
                                          state.moItem[0]['show_produce'] ==
                                          true;
                                      final updatedDetails = {
                                        'product_id':
                                            updatedProduct ??
                                            (state.moItem.isNotEmpty &&
                                                    state.moItem[0]['product_id']
                                                        is List
                                                ? state
                                                      .moItem[0]['product_id'][0]
                                                : null),
                                        'bom_id':
                                            updatedBom ??
                                            (state.moItem.isNotEmpty &&
                                                    state.moItem[0]['bom_id']
                                                        is List
                                                ? state.moItem[0]['bom_id'][0]
                                                : null),
                                        'user_id':
                                            updatedUser ??
                                            (state.moItem.isNotEmpty &&
                                                    state.moItem[0]['user_id']
                                                        is List
                                                ? state.moItem[0]['user_id'][0]
                                                : null),
                                        if (!showProduce)
                                          'product_qty':
                                              updatedQty ??
                                              state.moItem[0]['product_qty']
                                        else
                                          'qty_produced':
                                              updatedQty ??
                                              state.moItem[0]['qty_produced'],
                                        'date_start': _toOdooDate(
                                          updatedScheduleDate ??
                                              state.moItem[0]['date_start'],
                                        ),
                                        'date_finished': _toOdooDate(
                                          updatedEndDate ??
                                              state.moItem[0]['date_finished'],
                                        ),
                                      };
                                      _isSaving = true;
                                      context.read<MoFormBloc>().add(
                                        UpdateManufacturingDetails(
                                          updatedDetails,
                                          int.parse(moItem[0]['id'].toString()),
                                        ),
                                      );
                                      ReviewService().trackSignificantEvent();
                                      Future.delayed(
                                        const Duration(seconds: 3),
                                        () {
                                          if (!context.mounted) return;
                                          ReviewService().checkAndShowRating(
                                            context,
                                          );
                                        },
                                      );
                                      // Leaving edit mode and refreshing is handled by
                                      // the listener once the BLoC reports the write
                                      // landed.
                                    },
                              // Brand in both themes; grey with white text
                              // while the form is not complete, brand again
                              // with the wave loader while it saves.
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppStyle.primaryColor,
                                foregroundColor: Colors.white,
                                disabledBackgroundColor: disabledButtonColors(
                                  isDark,
                                  busy: _isSaving,
                                ).background,
                                disabledForegroundColor:
                                    MoboTheme.disabledButtonText,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                // A fixed 48: the wave loader is taller than the label, and
                                // would otherwise make the button grow when saving starts.
                                fixedSize: const Size.fromHeight(48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                elevation: 0,
                              ),
                              icon: _isSaving
                                  ? const SizedBox.shrink()
                                  : const Icon(
                                      HugeIcons.strokeRoundedNoteAdd,
                                      size: 20,
                                    ),
                              label: _isSaving
                                  ? const ButtonLoading(
                                      fontSize: 16,
                                      loaderSize: 24,
                                    )
                                  : const Text(
                                      'Save Manufacturing Order',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 16,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      )
                    : (state.moItem.isNotEmpty &&
                          state.moItem.first is Map &&
                          moCanProduce(state.moItem.first as Map))
                    ? MoProduceBar(
                        order: state.moItem.first as Map,
                        busy: state.isLoading || state.isLotBusy,
                        onEditQuantity: () =>
                            _showQuantityProducingDialog(context, state),
                        onProduce: () {
                          _bloc.add(ProduceAllMo(state.moItem));
                          ReviewService().trackSignificantEvent();
                        },
                      )
                    : null,
              ),
            );
          },
        ),
      ),
    );
  }

  /// Converts DateTime or string to Odoo-compatible datetime string
  String? _toOdooDate(dynamic value) {
    if (value == null) return null;

    if (value is DateTime) {
      final utc = value.toUtc();
      return DateFormat('yyyy-MM-dd HH:mm:ss').format(utc);
    }

    return value.toString();
  }

  /// Merges two lists of StockMove removing duplicates by productId
  List<StockMove> mergeWithoutDuplicates(
    List<StockMove> oldList,
    List<StockMove> newList,
  ) {
    final seen = <dynamic>{};
    final merged = [...oldList, ...newList];
    return merged.where((m) => seen.add(m.productId)).toList();
  }

  // ────────────────────────────────────────────────────────────────
  // Work Order Timer & Action Handlers
  // ────────────────────────────────────────────────────────────────

  /// A compact text field styled like the Profile screen's editable field:
  /// filled background, border only appears (in brand color) on focus.
  Widget _buildMoboTextField({
    required IconData icon,
    required bool isDark,
    TextEditingController? controller,
    String? hintText,
    TextInputType? keyboardType,
    ValueChanged<String>? onChanged,
    FormFieldValidator<String>? validator,
    bool readOnly = false,
    VoidCallback? onTap,
  }) {
    return Focus(
      child: Builder(
        builder: (context) {
          final hasFocus = Focus.of(context).hasFocus;
          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: MoboTheme.inputFill(isDark),
              border: Border.all(
                color: hasFocus ? MoboTheme.primaryColor : Colors.transparent,
                width: hasFocus ? 2 : 1,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: isDark ? Colors.white70 : Colors.black54,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: controller,
                      keyboardType: keyboardType,
                      style: MoboTheme.fieldValueStyle(isDark),
                      validator: validator,
                      readOnly: readOnly,
                      onTap: onTap,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                        hintText: hintText,
                        hintStyle: MoboTheme.fieldHintStyle(isDark),
                      ),
                      cursorColor: MoboTheme.primaryColor,
                      onChanged: onChanged,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// [setState] for the extensions in the part files, which may not call it.
  void _update(VoidCallback change) => setState(change);
}
