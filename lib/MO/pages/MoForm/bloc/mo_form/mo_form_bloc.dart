import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../../Dashboard/services/settings_storage_service.dart';
import '../../../../../shared/utils/odoo_error.dart';
import '../../models/mo_lot_info.dart';
import '../../models/mo_work_order.dart';
import '../../models/produce_outcome.dart';
import '../../models/product.dart';
import '../../models/stock_move.dart';
import '../../models/unbuild_outcome.dart';
import '../../service/mo_form_service.dart';
import '../../service/mo_production_service.dart';
import 'mo_form_event.dart';
import 'mo_form_state.dart';

/// Business logic component (BLOC) that manages the state of a Manufacturing Order form.
///
/// Handles:
/// - Loading MO data and related entities (moves, work orders, BOMs, users, etc.)
/// - Updating manufacturing order header fields
/// - Work order lifecycle (start / pause / stop)
/// - Real-time duration tracking for running work orders
/// - Actions: confirm, cancel, produce all, scrap, unbuild
/// - Lot/serial numbers: generate, pick, clear, and the wizards Odoo raises
///   while finishing an order
/// - Component consumption / product move modifications
class MoFormBloc extends Bloc<MoFormEvent, MoFormState> {
  final MoFormService moFormService;
  final SettingsStorageService settingsStorageService;

  /// Mark-as-done, lot/serial and wizard calls. Defaults to the real server;
  /// tests pass a fake.
  final MoProductionService productionService;
  Timer? _globalTimer;
  final Map<int, Timer> _workOrderTimers = {};

  /// What [MoFormService.loadMoStamp] said at the last check; a different
  /// answer means the order changed on the server. Null until first read.
  String? _serverStamp;

  MoFormBloc(
    this.moFormService,
    this.settingsStorageService, {
    MoProductionService? productionService,
  }) : productionService = productionService ?? MoProductionService(),
       super(const MoFormState()) {
    on<LoadMoFormData>(_onLoadMoFormData);
    on<RefreshMoFormData>(_onRefreshMoFormData);
    on<UpdateManufacturingDetails>(_onUpdateManufacturingDetails);
    on<StartWorkOrder>(_onStartWorkOrder);
    on<PauseWorkOrder>(_onPauseWorkOrder);
    on<StopWorkOrder>(_onStopWorkOrder);
    on<BlockWorkOrder>(_onBlockWorkOrder);
    on<UnblockWorkOrder>(_onUnblockWorkOrder);
    on<ScrapMo>(_onScrapMo);
    on<ConfirmInsufficientScrap>(_onConfirmInsufficientScrap);
    on<DismissInsufficientScrap>(_onDismissInsufficientScrap);
    on<ClearMoFormError>(_onClearError);
    on<ClearMoFormSuccess>(_onClearSuccess);
    on<UnbuildMo>(_onUnbuildMo);
    on<ConfirmInsufficientUnbuild>(_onConfirmInsufficientUnbuild);
    on<DismissInsufficientUnbuild>(_onDismissInsufficientUnbuild);
    on<ProduceQuantityMo>(_onProduceQuantityMo);
    on<SetQtyProducingMo>(_onSetQtyProducingMo);
    on<OrdersOpened>(
      (event, emit) => emit(state.copyWith(clearOrdersToOpen: true)),
    );
    on<ToggleMoPriority>(_onToggleMoPriority);
    on<SyncMoFormIfChanged>(_onSyncMoFormIfChanged);
    on<CancelMo>(_onCancelMo);
    on<ConfirmMo>(_onConfirmMo);
    on<PlanMo>(_onPlanMo);
    on<UnplanMo>(_onUnplanMo);
    on<ProduceAllMo>(_onProduceAllMo);
    on<GenerateProducingLot>(_onGenerateProducingLot);
    on<SetProducingLot>(_onSetProducingLot);
    on<ClearProducingLot>(_onClearProducingLot);
    on<OpenSerialMassProduce>(_onOpenSerialMassProduce);
    on<ProduceOutcomeReceived>(_onProduceOutcomeReceived);
    on<DismissProduceWizard>(_onDismissProduceWizard);
    on<UpdateProductMove>(_onUpdateProductMove);
    on<AddProductToLine>(_onAddProductToLine);
    on<DeleteProductMove>(_onDeleteProductMove);
    on<UpdateConsume>(_onUpdateConsume);
    on<UpdateEditingField>(_onUpdateEditingField);
    on<TickWorkOrder>(_onTickWorkOrder);
  }

  /// Adds [event] and completes once the BLoC is done with it — the first
  /// state that is no longer loading — with whether it went through.
  ///
  /// For a dialog whose button keeps loading until Odoo has answered (Scrap)
  /// and that stays open, with what was entered, when it fails; the page's
  /// snackbar says why.
  Future<bool> addAndWait(MoFormEvent event) async =>
      await addAndWaitForError(event) == null;

  /// Like [addAndWait], but completes with why it did not go through, for a
  /// dialog that shows the reason itself. Null when it went through.
  Future<String?> addAndWaitForError(MoFormEvent event) async {
    const fallback = 'Something went wrong. Please try again.';
    if (isClosed) return fallback;
    final done = stream.firstWhere((s) => !s.isLoading);
    add(event);
    try {
      final settled = await done.timeout(const Duration(minutes: 2));
      return settled.errorMessage.isEmpty ? null : settled.errorMessage;
    } on TimeoutException catch (e) {
      return odooErrorMessage(e, fallback: fallback);
    } catch (_) {
      // The page was closed before Odoo answered.
      return fallback;
    }
  }

  /// Loads all data required to display and edit a manufacturing order.
  ///
  /// The form is shown as soon as the order itself is in: its header,
  /// components, work orders, scraps and unbuilds. What only some actions need
  /// — the product list for adding a component, the block reasons — follows
  /// in the background. It used to be read first, along with every bill of
  /// materials and every user (all fields, none of them shown), which is what
  /// kept the form on its loading placeholders on a large database.
  Future<void> _onLoadMoFormData(
    LoadMoFormData event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await settingsStorageService.initialize();
      await moFormService.initializeClient();

      final data = await _readMo(event.moId);

      _initializeWorkOrderTimers(emit);

      emit(
        data
            .applyTo(state)
            .copyWith(
              isLoading: false,
              enableManufacturingDeadline:
                  settingsStorageService.getBool(
                    'enableManufacturingDeadline',
                  ) ??
                  true,
              enableOrderDeadline:
                  settingsStorageService.getBool('enableOrderDate') ?? true,
              showOverviewSmartTab:
                  settingsStorageService.getBool('showOverviewSmartTab') ??
                  true,
              showProductMoveSmartTab:
                  settingsStorageService.getBool('showProductMoveSmartTab') ??
                  true,
              showTraceabilitySmartTab:
                  settingsStorageService.getBool('showTraceabilitySmartTab') ??
                  true,
            ),
      );
    } catch (e) {
      final hasOrder = state.moItem.isNotEmpty;
      emit(
        state.copyWith(
          isLoading: false,
          // With nothing on screen the page itself says so, with a Retry.
          loadErrors: hasOrder
              ? null
              : {
                  ...state.loadErrors,
                  MoFormSection.order: odooErrorMessage(
                    e,
                    fallback: 'Please try again.',
                  ),
                },
          errorMessage: hasOrder
              ? odooErrorMessage(
                  e,
                  fallback:
                      'Could not load this manufacturing order. Please try '
                      'again.',
                )
              : null,
        ),
      );
      return;
    }

    // Behind the form already on screen; each loader answers [] on failure,
    // which must not take away what an earlier load brought in.
    try {
      final products = await moFormService.loadProducts();
      final lostReason = await moFormService.loadLostReason();
      emit(
        state.copyWith(
          products: products.isEmpty ? null : products,
          lostReason: lostReason.isEmpty ? null : lostReason,
        ),
      );
      _serverStamp = await moFormService.loadMoStamp(event.moId);
    } catch (_) {
      // The form is already shown; these lists load again with it.
    }
  }

  /// Reads everything the MO screen shows from the server, in one place, so
  /// every action ends by refreshing the same set of data.
  ///
  /// An action can change more than the thing it targeted: confirming creates
  /// work orders and reserves components, marking done consumes components and
  /// finishes work orders, a work-order button can move the order to "In
  /// Progress". Reloading only the header (or only the components) left the
  /// other panels showing the order as it was before the action — e.g. an order
  /// that was Done with every component still reading "Consumed 0.00".
  ///
  /// Loaded one after another: they share a single Odoo session.
  ///
  /// Never throws: a section that cannot be read is left out of the snapshot,
  /// with the reason in [_MoSnapshot.errors], and the others are still read. So
  /// an action that went through is not reported as failed because the reload
  /// after it did.
  Future<_MoSnapshot> _readMo(int moId) async {
    final errors = <MoFormSection, String>{};
    Future<T?> read<T>(MoFormSection section, Future<T> Function() load) async {
      try {
        return await load();
      } catch (e) {
        errors[section] = odooErrorMessage(e, fallback: 'Please try again.');
        return null;
      }
    }

    final moItem = await read(
      MoFormSection.order,
      () => moFormService.loadMo(moId),
    );
    // Without a connection every further read would only wait to fail as well.
    if (moItem == null) return _MoSnapshot(errors: errors);

    final moveProducts = await read(
      MoFormSection.components,
      () => moFormService.loadProductMoves(moId),
    );
    final workOrders = await read(
      MoFormSection.workOrders,
      () => moFormService.loadWorkOrders(moId),
    );
    final scrapProduct = await read(
      MoFormSection.scraps,
      () => moFormService.loadStockScrap(moId),
    );
    final unbuildOrders = await read(
      MoFormSection.unbuilds,
      () => moFormService.loadUnbuildOrders(moId),
    );
    final productScrap = await read(MoFormSection.scrapProducts, () async {
      // What can be scrapped follows from the components.
      if (moveProducts == null) return null;
      return moFormService.loadProductScrap(moItem, moveProducts);
    });
    final componentsError = errors[MoFormSection.components];
    if (componentsError != null) {
      errors[MoFormSection.scrapProducts] = componentsError;
    }
    return _MoSnapshot(
      moItem: moItem,
      moveProducts: moveProducts,
      workOrders: workOrders,
      scrapProduct: scrapProduct,
      unbuildOrders: unbuildOrders,
      productScrap: productScrap,
      errors: errors,
    );
  }

  /// Whether [productId] is lot/serial tracked, from what is already loaded:
  /// the products list, else the component line [moveId] being edited.
  ///
  /// Odoo is asked only when the products list is not complete, for a product
  /// found by searching. Unknown otherwise means "not tracked".
  Future<bool> _isTracked(int productId, {int? moveId}) async {
    for (final product in state.products) {
      if (product.id == productId) return product.isTracked;
    }
    if (moveId != null) {
      for (final move in state.moveProducts) {
        if (move.id == moveId && move.productIdValue == productId) {
          return move.isTracked;
        }
      }
    }
    if (state.products.length < MoFormService.pickerLimit) return false;
    return moFormService.isProductTracked(productId);
  }

  /// Id of the order on screen, or 0 before it has loaded.
  int get _currentMoId =>
      state.moItem.isNotEmpty ? int.parse(state.moItem[0]['id'].toString()) : 0;

  /// Silent full reload (no shimmer). A failed reload keeps what is on screen
  /// and says so in [MoFormState.loadErrors].
  Future<void> _onRefreshMoFormData(
    RefreshMoFormData event,
    Emitter<MoFormState> emit,
  ) async {
    try {
      await moFormService.initializeClient();
      final data = await _readMo(event.moId);
      if (data.moItem?.isNotEmpty ?? true) emit(data.applyTo(state));
    } catch (_) {
    } finally {
      final done = event.done;
      if (done != null && !done.isCompleted) done.complete();
    }
  }

  /// (Re)initializes timers for any work orders that were previously started.
  /// Called after initial data load.
  void _initializeWorkOrderTimers(Emitter<MoFormState> emit) {
    for (var timer in _workOrderTimers.values) {
      timer.cancel();
    }
    _workOrderTimers.clear();

    final activeWorkOrders = state.workOrderStarted.entries
        .where((entry) => entry.value)
        .map((entry) => entry.key)
        .toList();

    if (activeWorkOrders.isNotEmpty) {
      _startGlobalTimer(emit);
    }
  }

  /// Starts (or restarts) the global periodic timer that ticks every second
  /// to update durations of all running work orders.
  void _startGlobalTimer(Emitter<MoFormState> emit) {
    _globalTimer?.cancel();

    _globalTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      add(TickWorkOrder());
    });
  }

  /// Stops the global timer if no more work orders are running.
  void _stopGlobalTimer() {
    _globalTimer?.cancel();
    _globalTimer = null;
  }

  /// Core real-time duration logic:
  ///   • Adds 1 second to every work order marked as started
  ///   • Emits new durations map only if something changed
  ///   • Automatically stops global timer when no active work orders remain
  void _onTickWorkOrder(TickWorkOrder event, Emitter<MoFormState> emit) {
    final updatedDurations = <int, Duration>{};
    bool hasChanges = false;

    for (final entry in state.workOrderStarted.entries) {
      if (entry.value) {
        final currentDuration =
            state.workOrderDurations[entry.key] ?? Duration.zero;
        updatedDurations[entry.key] =
            currentDuration + const Duration(seconds: 1);
        hasChanges = true;
      }
    }

    if (hasChanges) {
      final currentDurations = Map<int, Duration>.from(
        state.workOrderDurations,
      );
      updatedDurations.forEach((key, value) {
        currentDurations[key] = value;
      });

      emit(state.copyWith(workOrderDurations: currentDurations));
    }

    final activeWorkOrders = state.workOrderStarted.entries
        .where((entry) => entry.value)
        .isNotEmpty;

    if (!activeWorkOrders) {
      _stopGlobalTimer();
    }
  }

  /// Prepares/resumes timer tracking for one specific work order.
  /// Currently mainly ensures global timer is running.
  void _startWorkOrderTimer(int workOrderId, Emitter<MoFormState> emit) {
    _workOrderTimers[workOrderId]?.cancel();
    _workOrderTimers.remove(workOrderId);

    _startGlobalTimer(emit);
  }

  /// Pauses timer for one work order:
  /// - calculates elapsed time since last start
  /// - adds it to total duration
  /// - removes start time & running flag
  void _pauseWorkOrderTimer(int workOrderId, Emitter<MoFormState> emit) {
    final startTime = state.workOrderStartTimes[workOrderId];
    if (startTime != null) {
      final elapsed = DateTime.now().difference(startTime);
      final currentDuration =
          state.workOrderDurations[workOrderId] ?? Duration.zero;
      final totalDuration = currentDuration + elapsed;

      final updatedDurations = Map<int, Duration>.from(state.workOrderDurations)
        ..[workOrderId] = totalDuration;

      final updatedStarted = Map<int, bool>.from(state.workOrderStarted)
        ..[workOrderId] = false;

      final updatedStartTimes = Map<int, DateTime>.from(
        state.workOrderStartTimes,
      )..remove(workOrderId);

      emit(
        state.copyWith(
          workOrderDurations: updatedDurations,
          workOrderStarted: updatedStarted,
          workOrderStartTimes: updatedStartTimes,
        ),
      );
    }

    final activeWorkOrders = state.workOrderStarted.entries
        .where((entry) => entry.value)
        .isNotEmpty;

    if (!activeWorkOrders) {
      _stopGlobalTimer();
    }
  }

  /// Fully stops timer tracking for one work order (usually after marking Done).
  void _stopWorkOrderTimer(int workOrderId, Emitter<MoFormState> emit) {
    _workOrderTimers[workOrderId]?.cancel();
    _workOrderTimers.remove(workOrderId);

    final updatedStarted = Map<int, bool>.from(state.workOrderStarted)
      ..[workOrderId] = false;

    final updatedStartTimes = Map<int, DateTime>.from(state.workOrderStartTimes)
      ..remove(workOrderId);

    emit(
      state.copyWith(
        workOrderStarted: updatedStarted,
        workOrderStartTimes: updatedStartTimes,
      ),
    );

    final activeWorkOrders = state.workOrderStarted.entries
        .where((entry) => entry.value)
        .isNotEmpty;

    if (!activeWorkOrders) {
      _stopGlobalTimer();
    }
  }

  // ────────────────────────────────────────────────
  //          Work Order Action Handlers
  // ────────────────────────────────────────────────

  /// Calls backend to start work order → updates local running state → starts timer
  Future<void> _onStartWorkOrder(
    StartWorkOrder event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      await moFormService.startWorkOrder(event.moId, event.workOrderId);

      _startWorkOrderTimer(event.workOrderId, emit);

      final updatedStarted = Map<int, bool>.from(state.workOrderStarted)
        ..[event.workOrderId] = true;

      final updatedStartTimes = Map<int, DateTime>.from(
        state.workOrderStartTimes,
      )..[event.workOrderId] = DateTime.now();

      final data = await _readMo(event.moId);

      emit(
        data
            .applyTo(state)
            .copyWith(
              workOrderStarted: updatedStarted,
              workOrderStartTimes: updatedStartTimes,
              isLoading: false,
            ),
      );
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not start the work order. Please try again.',
          ),
        ),
      );
    }
  }

  /// Pauses work order on backend → updates accumulated duration → stops timer counting
  Future<void> _onPauseWorkOrder(
    PauseWorkOrder event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      await moFormService.pauseWorkOrder(event.moId, event.workOrderId);

      _pauseWorkOrderTimer(event.workOrderId, emit);

      final data = await _readMo(event.moId);

      emit(data.applyTo(state).copyWith(isLoading: false));
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not pause the work order. Please try again.',
          ),
        ),
      );
    }
  }

  /// Marks work order done on backend → clears timer state
  Future<void> _onStopWorkOrder(
    StopWorkOrder event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      await moFormService.stopWorkOrder(event.moId, event.workOrderId);

      _stopWorkOrderTimer(event.workOrderId, emit);

      final data = await _readMo(event.moId);

      emit(data.applyTo(state).copyWith(isLoading: false));
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not finish the work order. Please try again.',
          ),
        ),
      );
    }
  }

  // ────────────────────────────────────────────────
  //          MO Header & Lifecycle Actions
  // ────────────────────────────────────────────────

  /// Updates core fields of the manufacturing order (product, qty, dates, responsible, BOM…)
  Future<void> _onUpdateManufacturingDetails(
    UpdateManufacturingDetails event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      final success = await moFormService.updateManufacturingDetails(
        event.updatedDetails,
        event.moId,
      );
      if (success) {
        // Components and work orders are derived from the product/BOM, so a
        // detail change can rewrite them server-side — reload them too or the
        // Components tab keeps rendering the pre-edit lines.
        final data = await _readMo(event.moId);
        emit(
          data.applyTo(state).copyWith(isLoading: false, editingField: null),
        );
      } else {
        emit(
          state.copyWith(
            isLoading: false,
            errorMessage: 'Failed to update manufacturing details',
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not save the changes. Please try again.',
          ),
        ),
      );
    }
  }

  /// Blocks a specific work order (typically when it encounters an issue at a work center).
  ///
  /// - Calls backend to register the block with reason & description
  /// - On success: adds work order ID to the local `blockedWorkOrderIds` set
  /// - Reloads the order, so the work-order list reflects the block
  Future<void> _onBlockWorkOrder(
    BlockWorkOrder event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      final success = await moFormService.blockWorkOrder(
        event.moId,
        event.workOrderId,
        event.workCenterId!,
        event.reasonId,
        event.description!,
      );
      if (success) {
        final blockedWorkOrderIds = Set<int>.from(state.blockedWorkOrderIds)
          ..add(event.workOrderId);
        final data = await _readMo(event.moId);
        emit(
          data
              .applyTo(state)
              .copyWith(
                blockedWorkOrderIds: blockedWorkOrderIds,
                isLoading: false,
                successMessage: 'Work order blocked successfully',
              ),
        );
      } else {
        emit(
          state.copyWith(
            isLoading: false,
            errorMessage: 'Failed to block work order',
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not block the work center. Please try again.',
          ),
        ),
      );
    }
  }

  /// Removes the block status from a work order.
  ///
  /// - Calls backend to unblock the work order at the given work center
  /// - On success: removes work order ID from the local `blockedWorkOrderIds` set
  Future<void> _onUnblockWorkOrder(
    UnblockWorkOrder event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      final success = await moFormService.unblockWorkOrder(
        event.moId,
        event.workOrderId,
        event.workCenterId!,
      );
      if (success) {
        final blockedWorkOrderIds = Set<int>.from(state.blockedWorkOrderIds)
          ..remove(event.workOrderId);
        final data = await _readMo(event.moId);
        emit(
          data
              .applyTo(state)
              .copyWith(
                blockedWorkOrderIds: blockedWorkOrderIds,
                isLoading: false,
                successMessage: 'Work order unblocked successfully',
              ),
        );
      } else {
        emit(
          state.copyWith(
            isLoading: false,
            errorMessage: 'Failed to unblock work order',
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not unblock the work center. Please try again.',
          ),
        ),
      );
    }
  }

  /// Registers scrapped quantity for one or more components/materials of the MO.
  ///
  /// - Sends scrap details to backend (including `lot_id` for tracked products)
  /// - On success: reloads the main MO record + updated scrap records
  /// - On insufficient stock: stores the warning so the UI can ask to confirm
  /// - On failure: surfaces the message Odoo itself would have shown
  Future<void> _onScrapMo(ScrapMo event, Emitter<MoFormState> emit) async {
    emit(state.copyWith(isLoading: true, errorMessage: ''));
    try {
      await moFormService.initializeClient();
      final result = await moFormService.scrapMo(event.scrapDetails);
      final moId = event.scrapDetails['production_id'] as int;

      if (result.success) {
        await _emitReloadedScrap(moId, emit);
      } else if (result.warning != null) {
        emit(
          state.copyWith(isLoading: false, pendingScrapWarning: result.warning),
        );
      } else {
        emit(
          state.copyWith(
            isLoading: false,
            errorMessage: result.error ?? 'Failed to scrap manufacturing order',
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Failed to scrap manufacturing order',
          ),
        ),
      );
    }
  }

  /// Confirms a scrap the user accepted despite insufficient stock.
  Future<void> _onConfirmInsufficientScrap(
    ConfirmInsufficientScrap event,
    Emitter<MoFormState> emit,
  ) async {
    emit(
      state.copyWith(
        isLoading: true,
        errorMessage: '',
        clearPendingScrapWarning: true,
      ),
    );
    try {
      await moFormService.initializeClient();
      final result = await moFormService.confirmInsufficientScrap(
        event.warning,
      );
      if (result.success) {
        await _emitReloadedScrap(event.moId, emit);
      } else {
        emit(
          state.copyWith(
            isLoading: false,
            errorMessage: result.error ?? 'Could not confirm the scrap',
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not confirm the scrap',
          ),
        ),
      );
    }
  }

  /// Drops the pending confirmation and the draft scrap behind it.
  ///
  /// The record only exists because validating it raised the warning, so
  /// discarding removes it again — same as the Odoo wizard's Discard button.
  Future<void> _onDismissInsufficientScrap(
    DismissInsufficientScrap event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(clearPendingScrapWarning: true));
    await moFormService.discardScrap(event.warning.scrapId);
  }

  /// Clears the error once it has been shown, so it is not repeated.
  void _onClearError(ClearMoFormError event, Emitter<MoFormState> emit) {
    if (state.errorMessage.isEmpty) return;
    emit(state.copyWith(errorMessage: ''));
  }

  /// Clears the success message once it has been shown, so it is not repeated.
  void _onClearSuccess(ClearMoFormSuccess event, Emitter<MoFormState> emit) {
    if (state.successMessage.isEmpty) return;
    emit(state.copyWith(successMessage: ''));
  }

  /// Reloads the whole order after a scrap went through: the scrap records,
  /// and also the components and header it can change.
  Future<void> _emitReloadedScrap(int moId, Emitter<MoFormState> emit) async {
    final data = await _readMo(moId);
    emit(
      data
          .applyTo(state)
          .copyWith(isLoading: false, clearPendingScrapWarning: true),
    );
  }

  /// Marks the entire manufacturing order as fully produced ("Produce All").
  ///
  /// Calls `button_mark_done` and then does what the web client does with the
  /// answer: finish, show Odoo's own error (e.g. *You need to supply a
  /// Lot/Serial Number for product…*), or open the wizard Odoo asks for.
  Future<void> _onProduceAllMo(
    ProduceAllMo event,
    Emitter<MoFormState> emit,
  ) async {
    // A second tap, or Produce All while a lot is being generated, would run
    // two server calls against the same order at once.
    if (state.isLoading || state.isLotBusy) return;
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      final moId = int.parse(event.moItem[0]['id'].toString());
      final outcome = await productionService.markDone(moId);
      await _settleProduction(moId, outcome, emit, expectDone: true);
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          isLotBusy: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Failed to mark as done to manufacturing order',
          ),
        ),
      );
    }
  }

  /// *Generate* next to the Lot/Serial Number field.
  Future<void> _onGenerateProducingLot(
    GenerateProducingLot event,
    Emitter<MoFormState> emit,
  ) => _runLotOperation(
    event.moId,
    emit,
    () => productionService.generateSerial(event.moId),
  );

  /// Pick an existing lot, or use (creating if needed) a typed name.
  Future<void> _onSetProducingLot(
    SetProducingLot event,
    Emitter<MoFormState> emit,
  ) => _runLotOperation(event.moId, emit, () async {
    final info = await _lotInfo();
    if (info == null) {
      return const ProduceFailed('The manufacturing order is not loaded yet.');
    }
    final lotId = event.lotId;
    return lotId != null
        ? productionService.setProducingLots(info, event.moId, [lotId])
        : productionService.useLotNamed(info, event.moId, event.newName!);
  });

  /// Empties the Lot/Serial Number field.
  Future<void> _onClearProducingLot(
    ClearProducingLot event,
    Emitter<MoFormState> emit,
  ) => _runLotOperation(event.moId, emit, () async {
    final info = await _lotInfo();
    if (info == null) {
      return const ProduceFailed('The manufacturing order is not loaded yet.');
    }
    return productionService.clearProducingLots(info, event.moId);
  });

  /// Odoo 17's *Mass Produce* button.
  Future<void> _onOpenSerialMassProduce(
    OpenSerialMassProduce event,
    Emitter<MoFormState> emit,
  ) => _runLotOperation(
    event.moId,
    emit,
    () => productionService.openSerialMassProduce(event.moId),
  );

  /// A wizard was answered; carry on with whatever Odoo said next.
  Future<void> _onProduceOutcomeReceived(
    ProduceOutcomeReceived event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(clearPendingProduceWizard: true, isLotBusy: true));
    try {
      await _settleProduction(event.moId, event.outcome, emit);
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          isLotBusy: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not refresh the manufacturing order.',
          ),
        ),
      );
    }
  }

  void _onDismissProduceWizard(
    DismissProduceWizard event,
    Emitter<MoFormState> emit,
  ) {
    emit(state.copyWith(clearPendingProduceWizard: true));
  }

  /// Runs one lot/serial operation behind the field's own busy indicator.
  Future<void> _runLotOperation(
    int moId,
    Emitter<MoFormState> emit,
    Future<ProduceOutcome> Function() operation,
  ) async {
    // Two Generates would create two lots; mixing with Produce All would race.
    if (state.isLotBusy || state.isLoading) return;
    emit(state.copyWith(isLotBusy: true, errorMessage: ''));
    try {
      final outcome = await operation();
      await _settleProduction(moId, outcome, emit);
    } catch (e) {
      emit(
        state.copyWith(
          isLotBusy: false,
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not update the lot/serial number.',
          ),
        ),
      );
    }
  }

  /// Turns a [ProduceOutcome] into state.
  ///
  /// The order is reloaded in every case: even a refusal can leave changes
  /// behind (a lot was set but the quantities could not follow), and a wizard
  /// is shown on top of what the server now holds.
  ///
  /// [expectDone] is for *Mark as Done*: if Odoo answered "finished" yet the
  /// order is still open, nothing was produced — on Odoo 19 a lot-tracked order
  /// without a lot answers by generating one and stopping, exactly as the web
  /// client does, and a silent reload would look like the button did nothing.
  Future<void> _settleProduction(
    int moId,
    ProduceOutcome outcome,
    Emitter<MoFormState> emit, {
    bool expectDone = false,
  }) async {
    // Finishing an order consumes its components, completes its work orders
    // and opens Unbuild/Scrap for the produced product, so all of it is
    // re-read, not just the header and the components.
    final snapshot = await _readMo(moId);
    final orderError = snapshot.errors[MoFormSection.order];
    var fresh = snapshot.applyTo(state);
    // Blanking the form (and the Lot/Serial field with it) because a reload
    // came back empty would be worse than showing the last known order.
    if (fresh.moItem.isEmpty && state.moItem.isNotEmpty) {
      fresh = fresh.copyWith(moItem: state.moItem);
    }

    switch (outcome) {
      case ProduceDone(:final openOrderIds):
        // What Odoo opens next — the backorder *Create backorder* just made.
        // Not this order itself (Odoo 20 sends it back after a work order).
        final toOpen = [
          for (final id in openOrderIds)
            if (id != moId) id,
        ];
        final stillOpen =
            expectDone &&
            // The order as it was before says nothing about it now.
            orderError == null &&
            fresh.moItem.isNotEmpty &&
            fresh.moItem.first is Map &&
            !const {
              'done',
              'cancel',
            }.contains((fresh.moItem.first as Map)['state']);
        emit(
          fresh.copyWith(
            isLoading: false,
            isLotBusy: false,
            clearPendingProduceWizard: true,
            errorMessage: stillOpen
                ? 'The order is not done yet. Check its Lot/Serial Number '
                      'and press Produce All again.'
                : (orderError == null
                      ? null
                      : 'Could not refresh the manufacturing order. '
                            '$orderError'),
            ordersToOpen: toOpen.isEmpty ? null : toOpen,
            successMessage: toOpen.isEmpty
                ? null
                : (toOpen.length == 1
                      ? 'Backorder created'
                      : '${toOpen.length} backorders created'),
          ),
        );
      case ProduceWizard(:final action):
        emit(
          fresh.copyWith(
            isLoading: false,
            isLotBusy: false,
            pendingProduceWizard: action,
          ),
        );
      case ProduceFailed(:final message):
        emit(
          fresh.copyWith(
            isLoading: false,
            isLotBusy: false,
            clearPendingProduceWizard: true,
            errorMessage: message,
          ),
        );
    }
  }

  /// Lot/serial view of the loaded order, or null before it has loaded.
  Future<MoLotInfo?> _lotInfo() async {
    if (state.moItem.isEmpty || state.moItem.first is! Map) return null;
    return MoLotInfo.fromMo(
      state.moItem.first as Map,
      major: await productionService.serverMajor(),
    );
  }

  /// Cancels the manufacturing order.
  ///
  /// - Calls backend cancel endpoint
  /// - On success: reloads the order, its components and work orders
  Future<void> _onCancelMo(CancelMo event, Emitter<MoFormState> emit) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      final success = await moFormService.cancelMo(event.moItem[0]['id']);
      if (success) {
        // Cancelling also cancels the components and work orders.
        final moId = int.parse(event.moItem[0]['id'].toString());
        final data = await _readMo(moId);
        emit(data.applyTo(state).copyWith(isLoading: false));
      } else {
        emit(
          state.copyWith(
            isLoading: false,
            errorMessage: 'Failed to cancel manufacturing order',
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback:
                'Could not cancel the manufacturing order. Please try again.',
          ),
        ),
      );
    }
  }

  /// Confirms the manufacturing order (usually from Draft → Confirmed).
  ///
  /// - Triggers backend confirmation
  /// - On success: reloads the order, its components and the generated work orders
  Future<void> _onConfirmMo(ConfirmMo event, Emitter<MoFormState> emit) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      final success = await moFormService.confirmMo(event.moItem[0]['id']);
      if (success) {
        // Confirming generates the work orders and reserves the components.
        final moId = int.parse(event.moItem[0]['id'].toString());
        final data = await _readMo(moId);
        emit(data.applyTo(state).copyWith(isLoading: false));
      } else {
        emit(
          state.copyWith(
            isLoading: false,
            errorMessage: 'Failed to confirm manufacturing order',
          ),
        );
      }
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback:
                'Could not confirm the manufacturing order. Please try again.',
          ),
        ),
      );
    }
  }

  /// Plans the work orders (`button_plan`), then reloads them with the dates
  /// Odoo gave them.
  Future<void> _onPlanMo(PlanMo event, Emitter<MoFormState> emit) => _schedule(
    event.moItem,
    emit,
    plan: true,
    fallback: 'Could not plan the work orders. Please try again.',
  );

  /// Unplans the work orders (`button_unplan`) and reloads them.
  Future<void> _onUnplanMo(UnplanMo event, Emitter<MoFormState> emit) =>
      _schedule(
        event.moItem,
        emit,
        plan: false,
        fallback: 'Could not unplan the work orders. Please try again.',
      );

  Future<void> _schedule(
    List<dynamic> moItem,
    Emitter<MoFormState> emit, {
    required bool plan,
    required String fallback,
  }) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      final moId = int.parse(moItem[0]['id'].toString());
      if (plan) {
        await moFormService.planMo(moId);
      } else {
        await moFormService.unplanMo(moId);
      }
      final data = await _readMo(moId);
      emit(data.applyTo(state).copyWith(isLoading: false));
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(e, fallback: fallback),
        ),
      );
    }
  }

  /// *Unbuild*. Odoo either unbuilds, asks to confirm because the product is
  /// not in stock in that quantity (kept in [MoFormState.pendingUnbuildWarning]
  /// for the page to ask), or refuses with its own message.
  Future<void> _onUnbuildMo(UnbuildMo event, Emitter<MoFormState> emit) async {
    emit(state.copyWith(isLoading: true, errorMessage: ''));
    try {
      await moFormService.initializeClient();
      final outcome = await moFormService.unbuildMo(
        event.moItem,
        quantity: event.quantity,
      );
      final moId = int.parse(event.moItem[0]['id'].toString());
      await _settleUnbuild(moId, outcome, emit);
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback:
                'Could not unbuild the manufacturing order. Please try again.',
          ),
        ),
      );
    }
  }

  Future<void> _onConfirmInsufficientUnbuild(
    ConfirmInsufficientUnbuild event,
    Emitter<MoFormState> emit,
  ) async {
    emit(
      state.copyWith(
        isLoading: true,
        errorMessage: '',
        clearPendingUnbuildWarning: true,
      ),
    );
    try {
      await moFormService.initializeClient();
      final outcome = await moFormService.confirmUnbuild(
        event.warning.unbuildId,
      );
      await _settleUnbuild(event.moId, outcome, emit);
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback:
                'Could not unbuild the manufacturing order. Please try again.',
          ),
        ),
      );
    }
  }

  Future<void> _onDismissInsufficientUnbuild(
    DismissInsufficientUnbuild event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(clearPendingUnbuildWarning: true));
    await moFormService.discardUnbuild(event.warning.unbuildId);
  }

  /// Turns an [UnbuildOutcome] into state; a finished unbuild reloads the
  /// order, whose Unbuilds link and stock moves it changed.
  Future<void> _settleUnbuild(
    int moId,
    UnbuildOutcome outcome,
    Emitter<MoFormState> emit,
  ) async {
    switch (outcome) {
      case UnbuildDone():
        final data = await _readMo(moId);
        emit(
          data
              .applyTo(state)
              .copyWith(
                isLoading: false,
                successMessage: 'Unbuild order validated',
              ),
        );
      case UnbuildNeedsConfirmation():
        emit(state.copyWith(isLoading: false, pendingUnbuildWarning: outcome));
      case UnbuildFailed(:final message):
        emit(state.copyWith(isLoading: false, errorMessage: message));
    }
  }

  /// *Produce* with a quantity. Settled like *Produce All*: Odoo's backorder
  /// question (or any other wizard) comes back as the pending wizard.
  Future<void> _onProduceQuantityMo(
    ProduceQuantityMo event,
    Emitter<MoFormState> emit,
  ) async {
    if (state.isLoading || state.isLotBusy) return;
    emit(state.copyWith(isLoading: true, errorMessage: ''));
    try {
      await moFormService.initializeClient();
      final outcome = await productionService.produceQuantity(
        event.moId,
        event.quantity,
      );
      await _settleProduction(event.moId, outcome, emit);
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          isLotBusy: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not produce the manufacturing order.',
          ),
        ),
      );
    }
  }

  /// The form's *Quantity* being produced. Behind the field's own busy
  /// indicator, not the page's progress bar: it is a one-field change.
  Future<void> _onSetQtyProducingMo(
    SetQtyProducingMo event,
    Emitter<MoFormState> emit,
  ) => _runLotOperation(
    event.moId,
    emit,
    () => productionService.setQtyProducing(event.moId, event.quantity),
  );

  /// Flips the star at once and writes it; puts it back if the write fails.
  Future<void> _onToggleMoPriority(
    ToggleMoPriority event,
    Emitter<MoFormState> emit,
  ) async {
    if (state.moItem.isEmpty || state.moItem.first is! Map) return;
    final before = state.moItem;
    final order = Map<String, dynamic>.from(before.first as Map);
    final starred = order['priority'] != '1';
    order['priority'] = starred ? '1' : '0';
    emit(state.copyWith(moItem: [order, ...before.skip(1)]));
    try {
      await moFormService.initializeClient();
      await moFormService.setPriority(event.moId, starred);
    } catch (e) {
      emit(
        state.copyWith(
          moItem: before,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not change the priority. Please try again.',
          ),
        ),
      );
    }
  }

  /// Re-reads the order when [MoFormService.loadMoStamp] says it changed on
  /// the server. Skipped while an action runs: that action re-reads it anyway.
  Future<void> _onSyncMoFormIfChanged(
    SyncMoFormIfChanged event,
    Emitter<MoFormState> emit,
  ) async {
    if (state.isLoading || state.isLotBusy || state.moItem.isEmpty) return;
    try {
      final stamp = await moFormService.loadMoStamp(event.moId);
      if (stamp == null) return;
      final previous = _serverStamp;
      _serverStamp = stamp;
      if (previous == null || previous == stamp) return;

      final data = await _readMo(event.moId);
      final order = data.moItem;
      if (order == null) {
        // A dropped connection: what is on screen stays, and the change is
        // still there to be picked up by the next check.
        _serverStamp = previous;
        return;
      }
      // A reload that came back empty keeps what is on screen, as does one
      // that raced an action started meanwhile.
      if (order.isEmpty || state.isLoading) return;
      emit(data.applyTo(state));
    } catch (_) {
      // A background check: what is on screen stays, and the next one
      // tries again.
    }
  }

  /// Updates an existing stock move / product line (change product, quantity, to-consume flag…).
  ///
  /// - Sends update to backend
  /// - Reloads full list of product moves
  Future<void> _onUpdateProductMove(
    UpdateProductMove event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      await moFormService.updateProductMove(
        event.productMoveId,
        event.productId,
        event.productName,
        // A tracked component's quantity comes from its lot lines.
        await _isTracked(event.productId, moveId: event.productMoveId)
            ? null
            : event.quantity,
        event.toConsume,
      );
      // The header's component availability follows the lines, so the whole
      // order is re-read, not just the lines.
      final data = await _readMo(_currentMoId);
      emit(data.applyTo(state).copyWith(isLoading: false));
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not update the component line.',
          ),
        ),
      );
    }
  }

  /// Adds a new component/product line to the manufacturing order.
  ///
  /// - Creates new stock move via backend
  /// - Reloads updated product moves list
  Future<void> _onAddProductToLine(
    AddProductToLine event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      await moFormService.addProductToLine(
        event.moId,
        event.productId,
        event.productName,
        event.toConsume,
        await _isTracked(event.productId) ? null : event.quantity,
        event.moProductId,
      );
      final data = await _readMo(event.moId);
      emit(data.applyTo(state).copyWith(isLoading: false));
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not add the component. Please try again.',
          ),
        ),
      );
    }
  }

  /// Removes a product/component line (stock move) from the manufacturing order.
  ///
  /// - Deletes via backend
  /// - Reloads updated product moves list
  Future<void> _onDeleteProductMove(
    DeleteProductMove event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      await moFormService.deleteProductMove(event.productMoveId);
      final data = await _readMo(_currentMoId);
      emit(data.applyTo(state).copyWith(isLoading: false));
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not delete the component. Please try again.',
          ),
        ),
      );
    }
  }

  /// Updates the consumed / picked quantity for a specific component move.
  ///
  /// Commonly used during production to record real consumption.
  /// Reloads the full product moves list afterward.
  Future<void> _onUpdateConsume(
    UpdateConsume event,
    Emitter<MoFormState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      await moFormService.initializeClient();
      await moFormService.updateConsume(event.productMoveId, event.picked);
      final data = await _readMo(_currentMoId);
      emit(data.applyTo(state).copyWith(isLoading: false));
    } catch (e) {
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: odooErrorMessage(
            e,
            fallback: 'Could not update the component. Please try again.',
          ),
        ),
      );
    }
  }

  /// Records which field is currently being edited (used mainly for UI focus/highlighting)
  void _onUpdateEditingField(
    UpdateEditingField event,
    Emitter<MoFormState> emit,
  ) {
    emit(state.copyWith(editingField: event.field));
  }

  /// Cleans up all timers when the bloc is being closed (important to prevent memory leaks)
  @override
  Future<void> close() {
    _globalTimer?.cancel();
    for (var timer in _workOrderTimers.values) {
      timer.cancel();
    }
    _workOrderTimers.clear();
    return super.close();
  }
}

/// A fresh server-side copy of everything the MO screen shows, read together by
/// [MoFormBloc._readMo]. A list that could not be read is null, with the reason
/// in [errors].
class _MoSnapshot {
  final List<dynamic>? moItem;
  final List<StockMove>? moveProducts;
  final List<MoWorkOrder>? workOrders;
  final List<dynamic>? scrapProduct;
  final List<dynamic>? unbuildOrders;
  final List<Product>? productScrap;
  final Map<MoFormSection, String> errors;

  const _MoSnapshot({
    this.moItem,
    this.moveProducts,
    this.workOrders,
    this.scrapProduct,
    this.unbuildOrders,
    this.productScrap,
    this.errors = const {},
  });

  /// [state] with every server-backed list that was read replaced by this
  /// snapshot's; the others keep what they had.
  MoFormState applyTo(MoFormState state) => state.copyWith(
    moItem: moItem,
    moveProducts: moveProducts,
    workOrders: workOrders,
    scrapProduct: scrapProduct,
    unbuildOrders: unbuildOrders,
    productScrap: productScrap,
    // Without the order the sections were not read again, so what was wrong
    // with them still is.
    loadErrors: moItem == null ? {...state.loadErrors, ...errors} : errors,
  );
}
