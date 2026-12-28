import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:mobo_manufacturing_app/shared/widgets/snackbar.dart';
import 'package:provider/provider.dart';
import '../../MO/pages/MoForm/models/work_center.dart';
import '../../Rating/review_service.dart';
import '../../shared/widgets/filter_group_widget.dart';
import '../../shared/widgets/list_kanban_header_widget.dart';
import '../data/work_order_timer_manager.dart';
import '../model/work_order.dart';
import '../providers/work_order_provider.dart';
import '../service/work_order_filters.dart';
import '../service/work_order_state_labels.dart';
import '../service/work_order_service.dart';
import '../widget/block_work_order_dialog.dart';
import '../widget/work_order_list_shimmer.dart';
import '../widget/work_order_list_tile.dart';
import '../../shared/quality/quality_checks_sheet.dart';
import '../../shared/widgets/no_results_empty_state.dart';

/// Main screen displaying the list of Work Orders (mrp.workorder records).
///
/// Features:
/// - Paginated list with pull-to-refresh
/// - Live/debounced search
/// - Advanced filter (status) & group-by (MO, Work Center, Status) bottom sheet
/// - Grouped view support with expand/collapse
/// - Real-time timer display for running work orders
/// - Start/Pause/Finish actions with loading states
/// - Empty/error states with Lottie animations
/// - Pagination controls with range display
class WorkOrderListPage extends StatefulWidget {
  const WorkOrderListPage({super.key});

  @override
  State<WorkOrderListPage> createState() => _WorkOrderListPageState();
}

class _WorkOrderListPageState extends State<WorkOrderListPage>
    with WidgetsBindingObserver {
  /// How often the rows on screen are re-read, so a work order started, paused
  /// or finished somewhere else (Odoo's backend, a tablet) shows up here
  /// without the user having to pull to refresh.
  static const _serverSyncInterval = Duration(seconds: 15);

  // Loading & error states
  bool isLoading = true;
  String? errorMessage;

  // UI timers
  Timer? _timer;
  final timerManager = WorkOrderTimerManager();
  Timer? _uiTimer;
  Timer? _syncTimer;

  // Pagination & search
  int totalCount = 0;
  String pageRange = '0-0';
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;

  // Initial loading flag
  bool isInitialLoading = true;
  bool isFilterApplied = false;

  // Reference data
  List<WorkCenter> workCenter = [];

  // Loading states per work order
  Map<int, bool> isLoadingMap = {};
  Map<int, bool> isDoneLoadingMap = {};
  Map<int, bool> isBlockActionLoadingMap = {};

  late final WorkOrderProvider provider;

  // Filter/group badges visibility
  bool hasFilters = false;
  bool hasGroupBy = false;

  /// Filters offered by the sheet, grouped into the sections it renders as
  /// separate chip rows.
  ///
  /// Odoo 19 merged the "Waiting" and "Pending" work order states into
  /// "Blocked", so the statuses offered follow what the server has.
  ///
  /// The status names are the server's own ("To Do", not "Ready", on Odoo 19
  /// and 20), and "Draft" is offered only where the backend has that filter.
  static Map<String, Map<String, String>> _filterSections({
    required bool blockedState,
    bool offersDraft = true,
    List<WorkCenter> workCenters = const [],
  }) => {
    "Status": {
      if (offersDraft) "Draft": "draft",
      WorkOrderStateLabels.text('ready', 'Ready'): "ready",
      if (blockedState) ...{
        WorkOrderStateLabels.text('blocked', 'Blocked'): "blocked",
      } else ...{
        WorkOrderStateLabels.text('waiting', 'Waiting'): "waiting",
        WorkOrderStateLabels.text('pending', 'Pending'): "pending",
      },
      WorkOrderStateLabels.text('progress', 'In Progress'): "progress",
      WorkOrderStateLabels.text('done', 'Finished'): "finished",
    },
    "Scheduling": {"Late": "late"},
    if (workCenters.isNotEmpty)
      "Work Center": workCenterFilterChoices(workCenters),
  };

  /// Group-by options. A null `value` is the "None" entry.
  static const Map<String, Map<String, dynamic>> _groupSections = {
    "None": {"value": null},
    "Manufacturing Order": {
      "value": "production_id",
      "description": "Cluster work orders by their manufacturing order",
    },
    "Work Center": {
      "value": "workcenter_id",
      "description": "Cluster work orders by the work center they run on",
    },
    "Status": {
      "value": "state",
      "description": "Cluster work orders by their current stage",
    },
  };

  /// Label → technical name, used for the group chip in the list header.
  static final Map<String, String> groupTechnicalNames = {
    for (final entry in _groupSections.entries)
      if (entry.value["value"] != null)
        entry.key: entry.value["value"] as String,
  };

  @override
  void initState() {
    super.initState();
    provider = context.read<WorkOrderProvider>();

    /// The provider is shared app-wide and outlives this page — the dashboard
    /// disposes the page on every tab switch — so what it holds can be both
    /// empty (after an account change) and stale (a work order created or
    /// started from a manufacturing order never passes through here). Both are
    /// settled on entry: a silent reload keeps the cached list on screen while
    /// the current page is refetched. Deferred to after the frame because both
    /// calls notify listeners synchronously.
    ///
    /// Leaving the tab also ends the search: the box is rebuilt empty with this
    /// page, so a list still filtered by the last visit's search would be
    /// showing results for something the box doesn't say. Clearing it reloads
    /// from page 0 behind the searching state, which makes the silent reload
    /// redundant.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!provider.isInitialized) {
        _initialize(provider);
      } else if (provider.searchText.isNotEmpty) {
        provider.setSearchText('');
      } else {
        provider.loadWorkOrders(silent: true);
      }
    });

    // UI refresh timer for real-time duration display
    _uiTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });

    WidgetsBinding.instance.addObserver(this);
    _syncTimer = Timer.periodic(_serverSyncInterval, (_) => _syncWithServer());

    // Debounced search listener
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncWithServer();
  }

  /// Re-reads the rows on screen in place (see
  /// [WorkOrderProvider.refreshInPlace]); the provider starts or drops the
  /// timers to match. Skipped while a load is already running, which does the
  /// same on its own.
  void _syncWithServer() {
    if (!mounted || provider.isPaginationLoading || provider.isLoading) return;
    provider.refreshInPlace();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncTimer?.cancel();
    _uiTimer?.cancel();
    _timer?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  /// Handles live search input with debounce (500ms delay)
  Future<void> _onSearchChanged() async {
    if (_debounce?.isActive ?? false) _debounce!.cancel();

    _debounce = Timer(const Duration(milliseconds: 500), () {
      context.read<WorkOrderProvider>().setSearchText(
        _searchController.text.trim(),
      );
    });
  }

  /// Opens the advanced filter & group-by bottom sheet modal
  void openFilterGroupBySheet(BuildContext context) {
    final provider = context.read<WorkOrderProvider>();

    List<String> tempFilters = appliedWorkOrderChoices(
      statuses: provider.selectedStatuses,
      workCenterIds: provider.selectedWorkCenterIds,
    );
    String? tempGroupBy = provider.groupBy;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (context, setDialogState) {
          return FilterGroupWidget(
            title: 'Work Orders',
            setDialogState: setDialogState,
            filterMap: _filterSections(
              blockedState: provider.usesBlockedState,
              offersDraft: provider.offersDraftFilter,
              workCenters: provider.workCenters,
            ),
            groupMap: _groupSections,
            tempFilters: tempFilters,
            tempGroupBy: tempGroupBy,
            onGroupByChanged: (value) => tempGroupBy = value,
            onDateUnitChanged: (_) {},
            onClear: () {
              _searchController.clear();
              provider.clearAll();
              Navigator.pop(context);
            },
            onSubmit: () {
              provider.applyFilters(
                statuses: [
                  for (final choice in tempFilters)
                    if (!choice.startsWith(workCenterFilterPrefix)) choice,
                ],
                workCenterIds: [
                  for (final choice in tempFilters)
                    if (choice.startsWith(workCenterFilterPrefix))
                      ?int.tryParse(
                        choice.substring(workCenterFilterPrefix.length),
                      ),
                ],
                groupBy: tempGroupBy,
              );
              Navigator.pop(context);
            },
          );
        },
      ),
    );
  }

  /// Opens Odoo's own "Block Workcenter" wizard (a required reason + an
  /// optional description), then blocks via [WorkOrderProvider] — the same
  /// backend call Odoo's dialog makes, identical on 17/18/19/20.
  Future<void> _handleBlockWorkOrder(WorkOrder wo) async {
    await showDialog(
      context: context,
      builder: (_) => BlockWorkOrderDialog(
        reasons: provider.lostReasons,
        onBlock: (reasonId, description) async {
          setState(() => isBlockActionLoadingMap[wo.id] = true);
          final success = await provider.blockWorkOrder(
            workCenterId: wo.workCenterId,
            reasonId: reasonId,
            description: description,
          );
          if (!mounted) return;
          setState(() => isBlockActionLoadingMap[wo.id] = false);
          if (success) {
            CustomSnackbar.showSuccess(
              context,
              'Work order blocked successfully',
            );
          } else if (provider.alertMessage != null) {
            CustomSnackbar.showError(context, provider.alertMessage!);
          }
        },
      ),
    );
  }

  /// Unblocks immediately — Odoo's own Unblock has no wizard either: clicking
  /// the red status dot calls `button_unblock` right away.
  Future<void> _handleUnblockWorkOrder(WorkOrder wo) async {
    setState(() => isBlockActionLoadingMap[wo.id] = true);
    final success = await provider.unblockWorkOrder(wo.id);
    if (!mounted) return;
    setState(() => isBlockActionLoadingMap[wo.id] = false);
    if (success) {
      CustomSnackbar.showSuccess(context, 'Work order unblocked successfully');
    } else if (provider.alertMessage != null) {
      CustomSnackbar.showError(context, provider.alertMessage!);
    }
  }

  /// The quality checks Odoo still wants done on [wo], done first (see
  /// [ensureQualityChecksDone]); whether to go on and finish it. The list is
  /// refreshed when not, since passing a check can start the work order.
  Future<bool> _qualityChecksDone(WorkOrder wo) async {
    final goOn = await ensureQualityChecksDone(
      context,
      workOrderId: wo.id,
      workOrderName: wo.operation,
    );
    if (!goOn && mounted) {
      await context.read<WorkOrderProvider>().refreshInPlace();
    }
    return goOn;
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<WorkOrderProvider>(
      builder: (context, provider, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;

        return Scaffold(
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          body: Column(
            children: [
              // Search, filter chips and pagination
              ListKanbanHeaderWidget(
                title: 'Work Orders',
                controller: _searchController,
                selectedFilters: appliedWorkOrderChoices(
                  statuses: provider.selectedStatuses,
                  workCenterIds: provider.selectedWorkCenterIds,
                ),
                selectedGroupBy: provider.groupBy,
                groupMap: groupTechnicalNames,
                currentPageCount: provider.pageRange,
                totalCount: '${provider.totalCount}',
                displayedCount: provider.hasNextPage
                    ? (provider.currentPage + 1) * WorkOrderService.itemsPerPage
                    : provider.totalCount,
                currentPage: provider.currentPage + 1,
                isSearchLoading: provider.isSearching,
                isPaginationLoading: provider.isPaginationLoading,
                onPressed: () => openFilterGroupBySheet(context),
                onPrevious: () => provider.previousPage(),
                onNext: () => provider.nextPage(),
              ),

              // Main content area
              Expanded(
                child: RefreshIndicator(
                  // Silent: the pull indicator is the feedback, and the rows stay
                  // on screen instead of being swapped for the placeholder.
                  onRefresh: () => provider.loadWorkOrders(silent: true),
                  child: provider.groupBy != null
                      ? _buildGroupedWorkOrdersList(isDark)
                      : _buildWorkOrdersList(context),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Builds full-screen error state with Lottie animation and retry button
  Widget _buildErrorState(bool isDark) {
    return Center(
      child: _buildCenteredLottie(
        lottie: 'assets/Error_404.json',
        title: 'Something went wrong',
        subtitle: 'Tap Retry to refresh',
        isDark: isDark,
        button: RetryButton(
          onPressed: () => _initialize(context.read<WorkOrderProvider>()),
        ),
      ),
    );
  }

  /// Loads the page, and says so when a list its pickers need did not load.
  Future<void> _initialize(WorkOrderProvider provider) async {
    await provider.initialize();
    final alert = provider.alertMessage;
    if (!mounted || alert == null || provider.errorMessage != null) return;
    CustomSnackbar.showError(context, alert);
  }

  /// Builds the grouped work orders list view when grouping is active
  Widget _buildGroupedWorkOrdersList(bool isDark) {
    final groupedItems = buildGroupedWorkOrders(
      items: provider.workOrders,
      groupBy: provider.groupBy!,
    );

    return provider.hasError
        ? _buildErrorState(isDark)
        : provider.isSearching ||
              provider.isLoading ||
              provider.isPaginationLoading
        ? _buildShimmerListForSearch()
        : provider.workOrders.isEmpty
        ? _buildEmptyState(isDark)
        : ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            itemCount: groupedItems.length,
            itemBuilder: (context, index) {
              final group = groupedItems[index];
              final groupName = group['group'] as String;
              final groupItems = group['items'] as List<WorkOrder>;
              final isExpanded = provider.groupExpanded[groupName] ?? true;

              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[900] : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.06),
                  ),
                ),
                child: Column(
                  children: [
                    InkWell(
                      onTap: () => provider.toggleGroup(groupName),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    groupName,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black87,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${groupItems.length} item${groupItems.length != 1 ? 's' : ''}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: isDark
                                          ? Colors.grey[400]
                                          : Colors.grey[700],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              isExpanded
                                  ? Icons.keyboard_arrow_up
                                  : Icons.keyboard_arrow_down,
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                          ],
                        ),
                      ),
                    ),

                    if (isExpanded)
                      ...groupItems.map(
                        (wo) => Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: WorkOrderListTile(
                            workOrder: wo,
                            isBlocked: wo.isBlocked,
                            statusIsAuthoritative: provider.usesBlockedState,
                            isStarted: provider.isTimerRunning(wo.id),
                            realDuration: provider.isTimerRunning(wo.id)
                                ? provider.getElapsedTime(wo.id)
                                : provider.parseFormattedDuration(
                                    wo.formattedDuration,
                                  ),
                            onStart: () async {
                              setState(() => isLoadingMap[wo.id] = true);
                              try {
                                await provider.startWorkOrder(
                                  wo.id,
                                  wo.formattedDuration,
                                );
                                ReviewService().trackSignificantEvent();
                                Future.delayed(const Duration(seconds: 3), () {
                                  if (!context.mounted) return;
                                  ReviewService().checkAndShowRating(context);
                                });
                              } finally {
                                if (mounted) {
                                  setState(() => isLoadingMap[wo.id] = false);
                                }
                              }
                            },

                            onPause: () async {
                              setState(() => isLoadingMap[wo.id] = true);
                              try {
                                await provider.pauseWorkOrder(wo.id);
                                ReviewService().trackSignificantEvent();
                                Future.delayed(const Duration(seconds: 3), () {
                                  if (!context.mounted) return;
                                  ReviewService().checkAndShowRating(context);
                                });
                              } finally {
                                if (mounted) {
                                  setState(() => isLoadingMap[wo.id] = false);
                                }
                              }
                            },

                            onDone: () async {
                              setState(() => isDoneLoadingMap[wo.id] = true);
                              try {
                                if (!await _qualityChecksDone(wo)) return;
                                await provider.finishWorkOrder(wo.id);
                                ReviewService().trackSignificantEvent();
                                Future.delayed(const Duration(seconds: 3), () {
                                  if (!context.mounted) return;
                                  ReviewService().checkAndShowRating(context);
                                });
                              } finally {
                                if (mounted) {
                                  setState(
                                    () => isDoneLoadingMap[wo.id] = false,
                                  );
                                }
                              }
                            },
                            onBlock: () => _handleBlockWorkOrder(wo),
                            onUnblock: () => _handleUnblockWorkOrder(wo),
                            isLoading: isLoadingMap[wo.id] ?? false,
                            isDoneLoading: isDoneLoadingMap[wo.id] ?? false,
                            isBlockActionLoading:
                                isBlockActionLoadingMap[wo.id] ?? false,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          );
  }

  /// Builds a centered placeholder with Lottie animation, title, subtitle, and optional action button
  /// Used for empty states, error states, and loading fallbacks
  Widget _buildCenteredLottie({
    required String lottie,
    required String title,
    String? subtitle,
    Widget? button,
    required bool isDark,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Lottie.asset(lottie, width: 260),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : const Color(0xFF1A1A1A),
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                  if (button != null) ...[const SizedBox(height: 12), button],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The placeholder shown whenever the list is waiting on the server: the
  /// first load, a search, a filter or grouping change, a page turn, a retry.
  Widget _buildShimmerListForSearch() => const WorkOrderListShimmer();

  /// Builds full-screen empty state with Lottie animation and optional clear filters button
  ///
  /// Uses [AlwaysScrollableScrollPhysics] so the shared [RefreshIndicator]
  /// at the call site can still detect the pull gesture over this content.
  Widget _buildEmptyState(bool isDark) {
    return NoResultsEmptyState(
      emptyTitle: 'No work orders found',
      showClearFilters:
          provider.hasFiltersApplied ||
          provider.groupBy != null ||
          _searchController.text.isNotEmpty,
      onClearFilters: () {
        _searchController.clear();
        provider.clearAll();
      },
    );
  }

  /// Human-readable status label mapping
  String _humanStatus(String raw) {
    final String fallback;
    switch (raw) {
      case 'pending':
        fallback = 'Waiting for another WO';
      case 'waiting':
        fallback = 'Waiting for Components';
      case 'blocked':
        fallback = 'Blocked';
      case 'ready':
        fallback = 'Ready';
      case 'progress':
        fallback = 'In Progress';
      case 'done':
        fallback = 'Finished';
      case 'cancel':
        fallback = 'Cancelled';
      default:
        fallback = raw;
    }
    return WorkOrderStateLabels.text(raw, fallback);
  }

  List<Map<String, dynamic>> buildGroupedWorkOrders({
    required List<WorkOrder> items,
    required String groupBy,
  }) {
    final Map<String, List<WorkOrder>> groupedMap = {};

    for (final wo in items) {
      String groupKey;

      switch (groupBy) {
        case 'production_id':
          groupKey = wo.mo?.trim().isNotEmpty == true ? wo.mo! : 'None';
          break;

        case 'workcenter_id':
          groupKey = wo.workCenter.trim().isNotEmpty == true
              ? wo.workCenter
              : 'None';
          break;

        case 'state':
          if (wo.status.trim().isNotEmpty) {
            groupKey = _humanStatus(wo.status);
          } else {
            groupKey = 'None';
          }
          break;
        default:
          groupKey = 'None';
      }

      groupedMap.putIfAbsent(groupKey, () => []).add(wo);
    }

    return groupedMap.entries
        .map((e) => {'group': e.key, 'items': e.value})
        .toList();
  }

  /// Builds the standard (non-grouped) work orders list view
  ///
  /// Wrapped by a single [RefreshIndicator] at the call site (shared with
  /// the grouped view), so pull-to-refresh works consistently regardless of
  /// grouping state.
  Widget _buildWorkOrdersList(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: provider.hasError
                    ? _buildErrorState(isDark)
                    : provider.isSearching ||
                          provider.isLoading ||
                          provider.isPaginationLoading
                    ? _buildShimmerListForSearch()
                    : provider.workOrders.isEmpty
                    ? _buildEmptyState(isDark)
                    : ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: provider.workOrders.length,
                        itemBuilder: (context, index) {
                          final wo = provider.workOrders[index];

                          final isLoading = isLoadingMap[wo.id] ?? false;
                          final isDoneLoading =
                              isDoneLoadingMap[wo.id] ?? false;

                          return WorkOrderListTile(
                            workOrder: wo,
                            isBlocked: wo.isBlocked,
                            statusIsAuthoritative: provider.usesBlockedState,
                            isStarted: provider.isTimerRunning(wo.id),
                            realDuration: provider.isTimerRunning(wo.id)
                                ? provider.getElapsedTime(wo.id)
                                : provider.parseFormattedDuration(
                                    wo.formattedDuration,
                                  ),
                            onStart: () async {
                              setState(() => isLoadingMap[wo.id] = true);
                              try {
                                final success = await provider.startWorkOrder(
                                  wo.id,
                                  wo.formattedDuration,
                                );
                                if (!context.mounted) return;
                                if (!success && provider.alertMessage != null) {
                                  CustomSnackbar.showError(
                                    context,
                                    provider.alertMessage!,
                                  );
                                }
                              } finally {
                                if (mounted) {
                                  setState(() => isLoadingMap[wo.id] = false);
                                }
                              }
                            },
                            onPause: () async {
                              setState(() => isLoadingMap[wo.id] = true);
                              try {
                                final success = await provider.pauseWorkOrder(
                                  wo.id,
                                );
                                if (!context.mounted) return;
                                if (!success && provider.alertMessage != null) {
                                  CustomSnackbar.showError(
                                    context,
                                    provider.alertMessage!,
                                  );
                                }
                              } finally {
                                if (mounted) {
                                  setState(() => isLoadingMap[wo.id] = false);
                                }
                              }
                            },
                            onDone: () async {
                              setState(() => isDoneLoadingMap[wo.id] = true);
                              try {
                                if (!await _qualityChecksDone(wo)) return;
                                final success = await provider.finishWorkOrder(
                                  wo.id,
                                );
                                if (!context.mounted) return;
                                if (!success && provider.alertMessage != null) {
                                  CustomSnackbar.showError(
                                    context,
                                    provider.alertMessage!,
                                  );
                                }
                              } finally {
                                if (mounted) {
                                  setState(
                                    () => isDoneLoadingMap[wo.id] = false,
                                  );
                                }
                              }
                            },
                            onBlock: () => _handleBlockWorkOrder(wo),
                            onUnblock: () => _handleUnblockWorkOrder(wo),
                            isLoading: isLoading,
                            isDoneLoading: isDoneLoading,
                            isBlockActionLoading:
                                isBlockActionLoadingMap[wo.id] ?? false,
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
