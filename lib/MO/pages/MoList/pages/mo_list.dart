import 'dart:convert';

import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:lottie/lottie.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/model/mo_event.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../../../LoginPage/services/storage_service.dart';
import '../../../../core/providers/motion_provider.dart';
import '../../../../globals.dart';
import '../../../../shared/widgets/mobo/mobo_list_card.dart';
import '../../../../shared/widgets/custom_kanban_board.dart';
import '../../../../shared/widgets/custom_kanban_tile.dart';
import '../../../../shared/widgets/filter_group_widget.dart';
import '../../../../shared/widgets/list_kanban_header_widget.dart';
import '../../../../shared/widgets/mobo/mobo_theme.dart';
import '../../../../shared/widgets/snackbar.dart';
import '../../../services/manufacturing_order_service.dart';
import '../../../services/mo_display.dart';
import '../../../../shared/navigation/app_page_route.dart';
import '../../../services/mo_filters.dart';
import '../../../widgets/shimmer_loading.dart';
import '../../MoForm/models/user_model.dart';
import '../../MoForm/pages/mo_form_view_page.dart';
import '../bloc/mo_graph_event.dart';
import '../bloc/mo_list_bloc.dart';
import '../bloc/mo_list_event.dart';
import '../bloc/mo_list_state.dart';
import '../service/mo_list_service.dart';
import '../widgets/appointment_bottom_sheet.dart';
import 'create_mo_page.dart';
import '../widgets/mo_calendar_card.dart';
import '../../../../shared/widgets/no_results_empty_state.dart';

/// Top-level page that displays the list of Manufacturing Orders (MOs).
///
/// Delegates to `MOListView` for stateful behavior.
class MOListPage extends StatelessWidget {
  const MOListPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const MOListView();
  }
}

/// Stateful view that shows Manufacturing Orders in multiple modes:
/// • List view (paginated cards)
/// • Kanban view (grouped by status)
/// • Calendar view (scheduled MOs)
/// • Graph view (monthly quantity chart)
///
/// Features:
/// • Search bar + advanced filter/group-by bottom sheet
/// • Pull-to-refresh
/// • Pagination with page range indicator
/// • Floating action button to create new MO
/// • Dark mode support
/// • Reduced motion compatibility
class MOListView extends StatefulWidget {
  const MOListView({super.key});

  @override
  State<MOListView> createState() => MOListViewState();
}

class MOListViewState extends State<MOListView> {
  final TextEditingController _searchController = TextEditingController();
  DateTime? selectedScheduleDate;
  DateTime? selectedEndDate;
  late StorageService storageService;
  late MoListService moService;
  String? selectedStatus;
  String? selectedView = "list";
  int currentPage = 0;
  final int _itemsPerPage = 40;
  bool isLoadingMore = false;
  final ManufacturingOrderService _odooService = ManufacturingOrderService();
  List<MOEvent> _appointments = [];
  List<dynamic> graph = [];
  ChartType _chartType = ChartType.bar;
  Map<int, num> monthQty = {};
  String _selectedFilter = 'qty_produced';
  String errorMessage = '';
  List<dynamic> activityTypes = [];
  int? selectedActivityType;
  String? selectedActivityTypeName;
  List<UserModel> users = [];
  int? selectedUser;
  String? selectedUserName;
  DateTime? selectedDueDate;
  TextEditingController summaryController = TextEditingController();
  TextEditingController noteController = TextEditingController();
  bool hasFilters = false;
  bool hasGroupBy = false;

  /// Group-by options. A null `value` is the "None" entry, which the sheet
  /// renders first and follows with a divider.
  static const Map<String, Map<String, dynamic>> _groupSections = {
    "None": {"value": null},
    "Product": {
      "value": "product",
      "description": "Cluster orders by the product being manufactured",
    },
    "Status": {
      "value": "status",
      "description": "Cluster orders by their current stage",
    },
    "Procurement Group": {
      "value": "group",
      "description": "Cluster orders by the procurement that triggered them",
    },
  };

  /// Label → technical name, used for the group chip in the list header.
  static final Map<String, String> groupTechnicalNames = {
    for (final entry in _groupSections.entries)
      if (entry.value["value"] != null)
        entry.key: entry.value["value"] as String,
  };
  DateTime _focusedDay = DateTime.now();
  DateTime? _selectedDay;

  List<MOEvent> _getEventsForDay(DateTime day) {
    return _appointments.where((appt) {
      return !day.isBefore(appt.startTime) && !day.isAfter(appt.endTime);
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    storageService = StorageService();
    moService = MoListService();
    // Background loads for the calendar, the graph and the activity pickers.
    // Nobody awaits them, so a failure — a server that answers with a web page
    // instead of data, a dropped connection — would be an unhandled exception;
    // the list has its own loading and error states, and these simply stay empty.
    loadCalendarMo().catchError((Object _) {});
    loadActivityData().catchError((Object _) {});

    /// The bloc is shared app-wide and is reset when the account changes, so it
    /// can be sitting in its initial state when this page opens. Loading here
    /// means the page never depends on somebody else having fetched for it.
    final bloc = context.read<MOListBloc>();
    if (bloc.state is MOListInitial) {
      bloc.add(const FetchMOList(page: 0));
    } else if (bloc.searchTerm.isNotEmpty) {
      /// Leaving the tab ends the search. The box is rebuilt empty with this
      /// page, so a list still filtered by the last visit's search would be
      /// showing results for something the box doesn't say. Refetched without
      /// it; the bloc keeps the status filters and grouping.
      bloc.add(
        FetchMOList(page: 0, itemsPerPage: _itemsPerPage, searchTerm: ''),
      );
    }
  }

  @override
  void dispose() {
    summaryController.dispose();
    noteController.dispose();
    super.dispose();
  }

  /// Loads activity types and users for filter bottom sheet
  Future<void> loadActivityData() async {
    await moService.initializeClient();
    final result = await moService.loadActivityType();
    final userResult = await moService.loadUsers();

    /// The dashboard swaps the body for whichever tab is selected, so this page
    /// is disposed the moment the user moves to Work Orders or Scrap — while
    /// these requests are still in flight.
    if (!mounted) return;

    setState(() {
      activityTypes = result;
      users = userResult;
    });
  }

  /// Refreshes calendar appointments based on current filters/search
  Future<void> applyCalendarFilter(
    String searchTerm,
    DateTime? startDate,
    DateTime? endDate,
  ) async {
    await _odooService.initializeClient();

    final manufacturingOrders = await _odooService.fetchManufacturingOrders(
      0,
      0,
      searchTerm: searchTerm,
      selectedFilters: [],
    );

    /// Bail out before building the appointment list: on a disposed page the
    /// work is thrown away anyway, and the `setState` below would throw.
    if (!mounted) return;

    _appointments = manufacturingOrders
        .where(
          (mo) =>
              mo['date_start'] != null &&
              mo['date_start'].toString().isNotEmpty,
        )
        .map((mo) {
          final rawStartDate = mo['date_start'];
          DateTime parsedStartDate = DateTime.parse(
            "${rawStartDate}Z",
          ).toLocal();

          final rawEndDate = mo['date_finished'];
          DateTime parsedEndDate = DateTime.parse("${rawEndDate}Z").toLocal();

          return MOEvent(
            startTime: parsedStartDate,
            endTime: parsedEndDate,
            subject: mo['name'] ?? 'MO',
            notes: jsonEncode(mo),
            color: AppStyle.primaryColor,
          );
        })
        .toList();

    /// Not awaited: `manufacturingOrders` is already a resolved list, and
    /// awaiting it only reintroduces an async gap after the `mounted` check
    /// above — which is precisely how the disposed-page crash slipped back in.
    graph = manufacturingOrders;
    computeMonthlyQty(graph, _selectedFilter);
    setState(() {});
  }

  /// Loads initial calendar data (all MOs with dates)
  Future<void> loadCalendarMo() async {
    await _odooService.initializeClient();
    final manufacturingOrders = await _odooService.fetchManufacturingOrders(
      0,
      0,
      searchTerm: '',
      selectedFilters: [],
    );

    /// Started from `initState`, so this routinely outlives the page: opening
    /// the MO tab and moving straight to another one disposes this state before
    /// the orders come back.
    if (!mounted) return;

    _appointments = manufacturingOrders
        .where(
          (mo) =>
              mo['date_start'] != null &&
              mo['date_start'].toString().isNotEmpty,
        )
        .map<MOEvent>((mo) {
          final rawStartDate = mo['date_start'];
          DateTime parsedStartDate = DateTime.parse(
            "${rawStartDate}Z",
          ).toLocal();

          final rawEndDate = mo['date_finished'];
          DateTime parsedEndDate = DateTime.parse("${rawEndDate}Z").toLocal();

          return MOEvent(
            startTime: parsedStartDate,
            endTime: parsedEndDate,
            subject: mo['name'] ?? 'MO',
            notes: jsonEncode(mo),
            color: AppStyle.primaryColor,
          );
        })
        .toList();

    /// Not awaited: `manufacturingOrders` is already a resolved list, and
    /// awaiting it only reintroduces an async gap after the `mounted` check
    /// above — which is precisely how the disposed-page crash slipped back in.
    graph = manufacturingOrders;
    computeMonthlyQty(graph, _selectedFilter);

    setState(() {});
  }

  /// Fetches next/previous page of MOs via BLoC
  void _fetchPage(int page) {
    isLoadingMore = true;
    context.read<MOListBloc>().add(
      FetchMOList(page: page, itemsPerPage: _itemsPerPage),
    );
    Future.delayed(const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {
        isLoadingMore = false;
      });
    });
  }

  /// Opens the filter & group-by bottom sheet
  void openFilterGroupBySheet(BuildContext context) {
    final bloc = context.read<MOListBloc>();
    final currentState = bloc.state;

    List<String> tempFilters = [];
    String? tempGroupBy;
    String? tempStartDateUnit;

    if (currentState is MOListLoaded) {
      tempFilters = List.from(currentState.selectedFilters);
      tempGroupBy = currentState.selectedGroupBy;
      tempStartDateUnit = currentState.selectedStartDateUnit;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (context, setDialogState) {
          return FilterGroupWidget(
            title: 'Manufacturing Orders',
            setDialogState: setDialogState,
            filterMap: manufacturingOrderFilterSections,
            groupMap: _groupSections,
            tempFilters: tempFilters,
            tempGroupBy: tempGroupBy,
            tempDateUnit: tempStartDateUnit,
            onGroupByChanged: (value) => tempGroupBy = value,
            onDateUnitChanged: (value) => tempStartDateUnit = value,
            onClear: () {
              Navigator.pop(context);
              _searchController.clear();
              bloc.add(ClearFilters());
            },
            onSubmit: () {
              bloc.add(
                ApplyFiltersAndGroupBy(
                  filters: tempFilters,
                  groupBy: tempGroupBy,
                  startDateUnit: tempStartDateUnit,
                ),
              );
              Navigator.pop(context);
            },
          );
        },
      ),
    );
  }

  /// Returns human-readable status label from technical state
  String _getStatusLabel(String status) {
    switch (status.toLowerCase()) {
      case "draft":
        return "Draft";
      case "confirmed":
        return "Confirmed";
      case "done":
        return "Done";
      case "progress":
        return "In Progress";
      case "to_close":
        return "To Close";
      case "cancel":
        return "Cancel";
      default:
        return status;
    }
  }

  /// Returns color for status chip/label
  Color _getStatusColor(String status) => moStateColor(status);

  /// Order Odoo lists manufacturing states in, so the Kanban columns read
  /// left-to-right in workflow order rather than in whatever order the records
  /// happened to arrive.
  static const List<String> _stateOrder = [
    'draft',
    'confirmed',
    'progress',
    'to_close',
    'done',
    'cancel',
  ];

  /// Builds the Kanban column descriptors (`{'id', 'name'}`) from the states
  /// actually present in [items].
  List<Map<String, dynamic>> _kanbanStages(List<dynamic> items) {
    final states = <String>{};
    for (final item in items) {
      states.add((item['state'] ?? 'unknown').toString());
    }

    final ordered = states.toList()
      ..sort((a, b) {
        final ai = _stateOrder.indexOf(a);
        final bi = _stateOrder.indexOf(b);
        // Unknown states keep their alphabetical order, after the known ones.
        if (ai == -1 && bi == -1) return a.compareTo(b);
        if (ai == -1) return 1;
        if (bi == -1) return -1;
        return ai.compareTo(bi);
      });

    return ordered
        .map((s) => {'id': s.hashCode, 'name': _getStatusLabel(s)})
        .toList();
  }

  /// Refreshes the entire MO list via BLoC
  ///
  /// Asked for when an order that was opened from the list is closed, so what
  /// was changed there shows. It keeps the search, filters, grouping and page
  /// the list was on: it only reloads them.
  ///
  /// [firstPage] goes back to the first page instead, for when a new order
  /// should show where it sorts.
  Future<void> refreshMo({bool firstPage = false}) async {
    final bloc = context.read<MOListBloc>();
    final state = bloc.state;
    final loaded = state is MOListLoaded ? state : _lastLoaded;
    bloc.add(
      FetchMOList(
        page: firstPage ? 0 : loaded?.currentPage ?? 0,
        itemsPerPage: loaded?.itemsPerPage ?? _itemsPerPage,
      ),
    );
  }

  /// Extracts MO items from calendar appointments (for graph/filtering)
  List<Map<String, dynamic>> get moItemsFromAppointments {
    return _appointments.map((appointment) {
      if (appointment.notes != null) {
        return Map<String, dynamic>.from(jsonDecode(appointment.notes!));
      }
      return <String, dynamic>{};
    }).toList();
  }

  /// View modes offered by the header's view switcher.
  static const List<ViewOption> _viewOptions = [
    ViewOption(value: 'list', label: 'List', icon: Icons.menu),
    ViewOption(value: 'kanban', label: 'Kanban', icon: Icons.view_kanban),
    ViewOption(
      value: 'calendar',
      label: 'Calendar',
      icon: HugeIcons.strokeRoundedCalendar03,
    ),
    ViewOption(value: 'graph', label: 'Graph', icon: Icons.bar_chart),
  ];

  /// Last loaded list state, kept so the header's counts and chips do not blink
  /// back to zero while a search or page change is in flight — the BLoC emits
  /// `MOListLoading` on every keystroke.
  MOListLoaded? _lastLoaded;

  /// Builds the search / filter / pagination header shown above every view.
  ///
  /// Holds the search field, the filter button, the active filter & group
  /// chips, the view switcher and the pagination controls.
  Widget _buildHeader(MOListState state) {
    if (state is MOListLoaded) _lastLoaded = state;
    final loaded = state is MOListLoaded ? state : _lastLoaded;

    final total = loaded?.totalCount ?? 0;
    final page = loaded?.currentPage ?? 0;
    final perPage = loaded?.itemsPerPage ?? _itemsPerPage;

    // Records listed up to and including the current page — drives the
    // "next page" arrow.
    final listed = total == 0 ? 0 : ((page + 1) * perPage).clamp(0, total);

    return ListKanbanHeaderWidget(
      title: 'Manufacturing Orders',
      controller: _searchController,
      selectedFilters: loaded?.selectedFilters ?? const [],
      selectedGroupBy: loaded?.selectedGroupBy,
      groupMap: groupTechnicalNames,
      currentPageCount: loaded?.pageRange ?? '0',
      totalCount: '$total',
      displayedCount: listed,
      currentPage: page + 1,
      isSearchLoading: state is MOListLoading,
      isPaginationLoading: isLoadingMore,
      viewOptions: _viewOptions,
      selectedView: selectedView,
      onViewChanged: (view) => setState(() => selectedView = view),
      sortOptions: [
        for (final sort in manufacturingOrderSorts.entries)
          ViewOption(
            value: sort.value,
            label: sort.key,
            icon: Icons.sort_rounded,
          ),
      ],
      selectedSort: context.read<MOListBloc>().order,
      onSortChanged: (order) =>
          context.read<MOListBloc>().add(SortMOList(order)),
      onPressed: () => openFilterGroupBySheet(context),
      onChanged: _onSearchChanged,
      onPrevious: page > 0 ? () => _fetchPage(page - 1) : () {},
      onNext: listed < total ? () => _fetchPage(page + 1) : () {},
    );
  }

  /// Live search — the bloc keeps the active filters and grouping in place.
  void _onSearchChanged(String value) {
    context.read<MOListBloc>().add(FetchMOList(searchTerm: value));
  }

  /// Builds a centered message with Lottie animation, title, subtitle, and optional button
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

  /// The create (+) button of every view of the list.
  Widget _createMoButton() => FloatingActionButton(
    onPressed: _openCreateMo,
    tooltip: 'Add Manufacturing Order',
    child: Icon(HugeIcons.strokeRoundedPlusSign, size: 18),
  );

  /// Opens the New MO form; a created order shows in the list, from its first
  /// page, with a confirmation.
  void _openCreateMo() {
    final reduceMotion = Provider.of<MotionProvider>(
      context,
      listen: false,
    ).reduceMotion;
    Navigator.of(context)
        .push(
          AppPageRoute(
            reduceMotion: reduceMotion,
            builder: (_) => const CreateMOViewPage(),
          ),
        )
        .then((result) {
          if (result != true || !mounted) return;
          CustomSnackbar.showSuccess(
            context,
            'Manufacturing Order created successfully!',
          );
          refreshMo(firstPage: true);
        });
  }

  /// The card of one manufacturing order, in the plain and the grouped list
  /// alike: reference and status, product, quantities with their unit, and the
  /// start as Odoo's list shows it.
  Widget _buildMoCard(
    BuildContext context,
    Map<String, dynamic> item,
    bool isDark,
  ) {
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);

    final statusLabel = _getStatusLabel(item['state'] ?? '');
    final statusColor = _getStatusColor(item['state'] ?? '');
    final productName =
        item['product_id'] is List && (item['product_id'] as List).length > 1
        ? (item['product_id'][1] as String).replaceFirst(
            RegExp(r'^\[.*?\]\s*'),
            '',
          )
        : null;
    final start = moStartLabel(item['date_start']);
    // Red once the start has passed, orange on the day, as in Odoo's list.
    final startColor = start == null
        ? null
        : start.isPast
        ? StatusColors.red
        : start.isToday
        ? StatusColors.orange
        : null;

    return MoboListCard(
      onTap: () {
        Navigator.of(context).push(
          AppPageRoute(
            reduceMotion: motionProvider.reduceMotion,
            builder: (_) => MOFormViewPage(moItem: item, refreshMo: refreshMo),
          ),
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoboListCardHeader(
            title: item['name'] ?? 'Unnamed',
            badges: [StatusColors.buildStatusBadge(statusLabel, statusColor)],
          ),
          if (productName != null)
            MoboListCardLine('Product: $productName', top: 8),
          MoboListCardLine(
            'To Produce: ${moQuantityText(item['product_qty'], item)}',
          ),
          MoboListCardLine(
            'Produced: ${moQuantityText(item['qty_produced'], item)}',
          ),
          if (start != null)
            MoboListCardFooter(
              label: 'Scheduled Date',
              value: start.text,
              valueColor: startColor,
            ),
        ],
      ),
    );
  }

  /// Builds error UI with Lottie animation and retry button
  Widget _buildErrorState(bool isDark) {
    return Center(
      child: _buildCenteredLottie(
        lottie: 'assets/Error_404.json',
        title: 'Something went wrong',
        subtitle: 'Tap Retry to refresh',
        isDark: isDark,
        button: RetryButton(
          onPressed: () async {
            refreshMo();
          },
        ),
      ),
    );
  }

  // ────────────────────────────────────────────────
  // Main build method.
  // ────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);

    return Column(
      children: [
        BlocBuilder<MOListBloc, MOListState>(
          builder: (context, state) => _buildHeader(state),
        ),

        Expanded(
          child: BlocBuilder<MOListBloc, MOListState>(
            builder: (context, state) {
              if (state is MOListLoading) {
                return const ManufacturingOrderShimmer();
              }
              if (state is MOListError) {
                return _buildErrorState(isDark);
              }
              if (state is MOListLoaded) {
                if (state.moItems.isEmpty) {
                  hasFilters = state.selectedFilters.isNotEmpty;
                  hasGroupBy = (state.selectedGroupBy?.isNotEmpty ?? false);

                  return Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: NoResultsEmptyState(
                            emptyTitle: 'No manufacturing orders found',
                            showClearFilters:
                                hasFilters ||
                                hasGroupBy ||
                                _searchController.text.isNotEmpty,
                            onClearFilters: () {
                              _searchController.clear();
                              context.read<MOListBloc>().add(ClearFilters());
                            },
                          ),
                        ),
                      ),
                    ],
                  );
                }
                if (selectedView == "list") {
                  return Stack(
                    children: [
                      Column(
                        children: [
                          Expanded(
                            child: Stack(
                              children: [
                                if (state.selectedGroupBy != null &&
                                    state.selectedGroupBy!.isNotEmpty &&
                                    state.groupedMos.isNotEmpty) ...[
                                  Padding(
                                    padding: const EdgeInsets.all(8.0),
                                    child: RefreshIndicator(
                                      onRefresh: refreshMo,
                                      child: ListView.builder(
                                        physics:
                                            const AlwaysScrollableScrollPhysics(),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 8,
                                        ),
                                        itemCount: state.groupedMos.length,
                                        itemBuilder: (context, index) {
                                          final group = state.groupedMos[index];
                                          final groupName =
                                              group["group"] as String;
                                          final groupMos =
                                              group["mos"]
                                                  as List<Map<String, dynamic>>;
                                          final isExpanded =
                                              state.groupExpanded[groupName] ??
                                              true;

                                          return Container(
                                            margin: const EdgeInsets.only(
                                              bottom: 12,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? Colors.grey[900]
                                                  : Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              border: Border.all(
                                                color: isDark
                                                    ? Colors.white.withValues(
                                                        alpha: 0.08,
                                                      )
                                                    : Colors.black.withValues(
                                                        alpha: 0.06,
                                                      ),
                                              ),
                                            ),
                                            child: Column(
                                              children: [
                                                InkWell(
                                                  onTap: () {
                                                    context
                                                        .read<MOListBloc>()
                                                        .add(
                                                          ToggleGroupExpanded(
                                                            groupName,
                                                          ),
                                                        );
                                                  },
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.all(
                                                          16,
                                                        ),
                                                    child: Row(
                                                      children: [
                                                        Expanded(
                                                          child: Column(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .start,
                                                            children: [
                                                              Text(
                                                                groupName,
                                                                maxLines: 2,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: TextStyle(
                                                                  color: isDark
                                                                      ? Colors
                                                                            .white
                                                                      : Colors
                                                                            .black87,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                  fontSize: 15,
                                                                ),
                                                              ),
                                                              const SizedBox(
                                                                height: 4,
                                                              ),
                                                              Text(
                                                                '${groupMos.length} MO${groupMos.length != 1 ? 's' : ''}',
                                                                style: TextStyle(
                                                                  fontSize: 13,
                                                                  color: isDark
                                                                      ? Colors
                                                                            .grey[400]
                                                                      : Colors
                                                                            .grey[700],
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                        Icon(
                                                          isExpanded
                                                              ? Icons
                                                                    .keyboard_arrow_up
                                                              : Icons
                                                                    .keyboard_arrow_down,
                                                          color: isDark
                                                              ? Colors.white70
                                                              : Colors.black54,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                if (isExpanded)
                                                  ...groupMos.map(
                                                    (mo) => Padding(
                                                      padding:
                                                          const EdgeInsets.all(
                                                            8.0,
                                                          ),
                                                      child: _buildMoCard(
                                                        context,
                                                        mo,
                                                        isDark,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ] else ...[
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    child: RefreshIndicator(
                                      onRefresh: refreshMo,
                                      child: ListView.builder(
                                        itemCount: state.moItems.length,
                                        itemBuilder: (context, index) =>
                                            Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                  ),
                                              child: _buildMoCard(
                                                context,
                                                state.moItems[index],
                                                isDark,
                                              ),
                                            ),
                                      ),
                                    ),
                                  ),
                                ],
                                // Whatever the grouping: creating an order
                                // does not depend on how the list is shown.
                                Positioned(
                                  bottom: 16,
                                  right: 16,
                                  child: _createMoButton(),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                }

                if (selectedView == "kanban") {
                  return Stack(
                    children: [
                      CustomKanbanBoard<Map<String, dynamic>>(
                        // Edge to edge: the columns scroll to the screen's
                        // sides; the first starts in line with the header,
                        // the last (with its own 12 gap) ends 16 from the
                        // edge.
                        padding: const EdgeInsets.only(left: 16, right: 4),
                        data: state.moItems
                            .map((e) => Map<String, dynamic>.from(e))
                            .toList(),
                        stages: _kanbanStages(state.moItems),
                        getStageName: (item) =>
                            _getStatusLabel(item['state'] ?? 'unknown'),
                        getStageId: (item) =>
                            (item['state'] ?? 'unknown').toString().hashCode,
                        headerBuilder: (stageId, stageName, items) {
                          return Container(
                            width: CustomKanbanBoard.columnWidth,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    stageName.length > 30
                                        ? "${stageName.substring(0, 30)}  ${items.length}"
                                        : "$stageName  ${items.length}",
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                    overflow: TextOverflow.clip,
                                  ),
                                ),
                                const Spacer(),
                              ],
                            ),
                          );
                        },
                        itemBuilder: (item) {
                          final rawDate = item['date_start'];
                          String startDate = '';
                          if (rawDate != null &&
                              rawDate.toString().isNotEmpty) {
                            final parsedDate = DateTime.parse(
                              "${rawDate}Z",
                            ).toLocal();
                            startDate = DateFormat(
                              'MM/dd/yyyy HH:mm:ss',
                            ).format(parsedDate);
                          }

                          return CustomKanbanTile(
                            onTap: () {
                              Navigator.of(context).push(
                                AppPageRoute(
                                  reduceMotion: motionProvider.reduceMotion,
                                  builder: (_) => MOFormViewPage(
                                    moItem: item,
                                    refreshMo: refreshMo,
                                  ),
                                ),
                              );
                            },
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item['product_id'] is List
                                      ? (item['product_id'][1]?.toString() ??
                                            'Unnamed')
                                      : 'Unnamed',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Colors.white : Colors.black,
                                  ),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  "${item['product_qty'] ?? '0'} Units",
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.black45,
                                  ),
                                ),
                                if ((item['name'] ?? '')
                                    .toString()
                                    .isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    item['name'].toString(),
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.black87,
                                    ),
                                  ),
                                ],
                                if (startDate.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    startDate,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? Colors.white38
                                          : Colors.black54,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                      Positioned(
                        bottom: 16,
                        right: 16,
                        child: _createMoButton(),
                      ),
                    ],
                  );
                }
                if (selectedView == "calendar") {
                  return RefreshIndicator(
                    onRefresh: refreshMo,
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(16.0),
                            child: MoCalendarCard<MOEvent>(
                              focusedDay: _focusedDay,
                              selectedDay: _selectedDay,
                              eventLoader: _getEventsForDay,
                              onDaySelected: (selectedDay, focusedDay) {
                                setState(() {
                                  _selectedDay = selectedDay;
                                  _focusedDay = focusedDay;
                                });
                              },
                              onPageChanged: (focusedDay) {
                                setState(() => _focusedDay = focusedDay);
                              },
                            ),
                          ),
                        ),
                        if (_selectedDay != null) ...[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF2A2A2A)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: [
                                    if (!isDark)
                                      BoxShadow(
                                        color: Colors.grey.withValues(
                                          alpha: 0.2,
                                        ),
                                        blurRadius: 8,
                                        offset: const Offset(0, 4),
                                      ),
                                  ],
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? Colors.white.withValues(
                                                alpha: 0.6,
                                              )
                                            : AppStyle.primaryColor.withValues(
                                                alpha: 0.1,
                                              ),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        HugeIcons.strokeRoundedCalendar03,
                                        color: AppStyle.primaryColor,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            DateFormat(
                                              'MMM d, yyyy',
                                            ).format(_selectedDay!),
                                            style: TextStyle(
                                              fontSize: 16,
                                              height: 1.0,
                                              fontWeight: FontWeight.w600,
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black,
                                            ),
                                          ),
                                          const SizedBox(height: 7),
                                          Text(
                                            _getEventsForDay(
                                                  _selectedDay!,
                                                ).isEmpty
                                                ? 'No MOs scheduled for this day'
                                                : '${_getEventsForDay(_selectedDay!).length} MO(s) scheduled',
                                            style: TextStyle(
                                              fontSize: 14,
                                              height: 1.05,
                                              color: isDark
                                                  ? Colors.white70
                                                  : Colors.black87,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ] else ...[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF2A2A2A)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: [
                                    if (!isDark)
                                      BoxShadow(
                                        color: Colors.grey.withValues(
                                          alpha: 0.2,
                                        ),
                                        blurRadius: 8,
                                        offset: const Offset(0, 4),
                                      ),
                                  ],
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? Colors.white.withValues(
                                                alpha: 0.6,
                                              )
                                            : AppStyle.primaryColor.withValues(
                                                alpha: 0.1,
                                              ),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        HugeIcons.strokeRoundedCalendar03,
                                        color: AppStyle.primaryColor,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Select a date',
                                            style: TextStyle(
                                              fontSize: 16,
                                              height: 1.0,
                                              fontWeight: FontWeight.w600,
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black,
                                            ),
                                          ),
                                          const SizedBox(height: 7),
                                          Text(
                                            'Tap a date to view MO(s)',
                                            style: TextStyle(
                                              fontSize: 14,
                                              height: 1.05,
                                              color: isDark
                                                  ? Colors.white70
                                                  : Colors.black87,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                        SliverToBoxAdapter(child: SizedBox(height: 8)),
                        if (_selectedDay != null)
                          SliverList(
                            delegate: SliverChildBuilderDelegate((
                              context,
                              index,
                            ) {
                              final event = _getEventsForDay(
                                _selectedDay!,
                              )[index];

                              final timeStr =
                                  '${DateFormat('hh:mm a').format(event.startTime)}'
                                  ' - ${DateFormat('hh:mm a').format(event.endTime)}';

                              final item = event.notes != null
                                  ? Map<String, dynamic>.from(
                                      jsonDecode(event.notes!),
                                    )
                                  : <String, dynamic>{};

                              final label =
                                  item['code'] ?? event.subject ?? 'MO Item';

                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF2A2A2A)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    boxShadow: [
                                      BoxShadow(
                                        color: isDark
                                            ? Colors.black26
                                            : Colors.black.withValues(
                                                alpha: 0.08,
                                              ),
                                        blurRadius: 12,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: ListTile(
                                    title: Text(
                                      label,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      timeStr,
                                      style: TextStyle(
                                        color: Colors.grey.shade600,
                                      ),
                                    ),
                                    trailing: const Icon(
                                      Icons.arrow_forward_ios,
                                      size: 16,
                                    ),
                                    onTap: () {
                                      showModalBottomSheet(
                                        context: context,
                                        backgroundColor: isDark
                                            ? const Color(0xFF1F1F1F)
                                            : Colors.white,
                                        shape: const RoundedRectangleBorder(
                                          borderRadius: BorderRadius.vertical(
                                            top: Radius.circular(20),
                                          ),
                                        ),
                                        builder: (_) => AppointmentBottomSheet(
                                          appointment: event,
                                          item: item,
                                          onEdit: () {
                                            Navigator.pop(context);
                                            Navigator.of(context).push(
                                              AppPageRoute(
                                                reduceMotion:
                                                    motionProvider.reduceMotion,
                                                builder: (_) => MOFormViewPage(
                                                  moItem: item,
                                                  refreshMo: refreshMo,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              );
                            }, childCount: _getEventsForDay(_selectedDay!).length),
                          ),
                        const SliverToBoxAdapter(child: SizedBox(height: 80)),
                      ],
                    ),
                  );
                }

                if (selectedView == "graph") {
                  final maxValue = monthQty.values.isEmpty
                      ? 10
                      : monthQty.values.reduce((a, b) => a > b ? a : b);

                  final stepSize = (maxValue <= 5)
                      ? 1
                      : (maxValue <= 10)
                      ? 2
                      : (maxValue <= 50)
                      ? 5
                      : 10;

                  final roundedMaxY = ((maxValue / stepSize).ceil()) * stepSize;

                  return Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: RefreshIndicator(
                      onRefresh: refreshMo,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                height: 40,
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.grey[850]
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.grey[500]!
                                        : Colors.grey[300]!,
                                    width: 1,
                                  ),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton2<String>(
                                    isExpanded: false,
                                    value: _selectedFilter,
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black,
                                      fontSize: 13,
                                    ),
                                    buttonStyleData: const ButtonStyleData(
                                      height: 42,
                                      padding: EdgeInsets.only(
                                        left: 0,
                                        right: 6,
                                      ),
                                    ),
                                    iconStyleData: const IconStyleData(
                                      icon: Icon(
                                        Icons.keyboard_arrow_down,
                                        size: 16,
                                      ),
                                      iconSize: 16,
                                    ),

                                    dropdownStyleData: DropdownStyleData(
                                      maxHeight: 200,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        color: isDark
                                            ? Colors.grey[900]
                                            : Colors.white,
                                      ),
                                    ),

                                    items:
                                        const [
                                          'product_uom_qty',
                                          'qty_produced',
                                          'product_qty',
                                        ].map((filter) {
                                          String label;
                                          if (filter == 'product_uom_qty') {
                                            label = 'Product Quantity';
                                          } else if (filter == 'qty_produced') {
                                            label = 'Quantity Produced';
                                          } else {
                                            label = 'Quantity To Produce';
                                          }

                                          return DropdownMenuItem<String>(
                                            value: filter,
                                            child: Transform.translate(
                                              offset: const Offset(-6, 0),
                                              child: Text(label),
                                            ),
                                          );
                                        }).toList(),
                                    onChanged: (value) {
                                      if (value != null) {
                                        setState(() {
                                          _selectedFilter = value;
                                          computeMonthlyQty(
                                            graph,
                                            _selectedFilter,
                                          );
                                        });
                                      }
                                    },
                                  ),
                                ),
                              ),

                              const Spacer(),
                              Row(
                                children: [
                                  _buildChartTypeButton(
                                    icon: Icons.bar_chart,
                                    type: ChartType.bar,
                                    isDark: isDark,
                                  ),
                                  const SizedBox(width: 6),
                                  _buildChartTypeButton(
                                    icon:
                                        HugeIcons.strokeRoundedChartLineData03,
                                    type: ChartType.line,
                                    isDark: isDark,
                                  ),
                                ],
                              ),
                            ],
                          ),

                          const SizedBox(height: 20),
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF2A2A2A)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: [
                                  if (!isDark)
                                    BoxShadow(
                                      color: Colors.grey.withValues(alpha: 0.1),
                                      spreadRadius: 1,
                                      blurRadius: 2,
                                      offset: const Offset(0, 1),
                                    ),
                                ],
                              ),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  24,
                                  24,
                                  24,
                                  8,
                                ),
                                child: _buildChart(
                                  monthQty,
                                  _chartType,
                                  stepSize,
                                  roundedMaxY,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                } else {
                  return SizedBox.shrink();
                }
              }
              return const SizedBox.shrink();
            },
          ),
        ),
      ],
    );
  }

  Widget _buildChartTypeButton({
    required IconData icon,
    required ChartType type,
    required bool isDark,
  }) {
    final bool selected = _chartType == type;
    return InkWell(
      onTap: () => setState(() => _chartType = type),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: selected
              ? (isDark ? Colors.white : Colors.black)
              : (isDark ? Colors.grey[850] : Colors.transparent),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected
                ? (isDark ? Colors.white : Colors.black)
                : (isDark ? Colors.white : Colors.black),
          ),
        ),
        child: Icon(
          icon,
          size: 18,
          color: selected
              ? (isDark ? Colors.black : Colors.white)
              : (isDark ? Colors.white : Colors.black),
        ),
      ),
    );
  }

  void computeMonthlyQty(List<dynamic> moItems, String field) {
    monthQty = {};
    for (var mo in moItems) {
      if (mo['date_start'] != null) {
        final date = DateTime.tryParse(mo['date_start']);
        if (date != null) {
          final month = date.month;
          final qty = mo[field] ?? 0;
          monthQty[month] = (monthQty[month] ?? 0) + qty;
        }
      }
    }
  }

  Widget _buildChart(
    Map<int, num> monthQty,
    ChartType chartType,
    int stepSize,
    int roundedMaxY,
  ) {
    final barGroups = monthQty.entries.map((e) {
      return BarChartGroupData(
        x: e.key,
        barRods: [
          BarChartRodData(
            fromY: 0,
            toY: e.value.toDouble(),
            color: AppStyle.primaryColor,
            width: 30,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(6),
              bottom: Radius.zero,
            ),
          ),
        ],
      );
    }).toList();

    final lineSpots = monthQty.entries
        .map((e) => FlSpot(e.key.toDouble(), e.value.toDouble()))
        .toList();

    const monthNames = [
      '',
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];

    switch (chartType) {
      case ChartType.bar:
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return BarChart(
          BarChartData(
            maxY: roundedMaxY.toDouble(),
            barGroups: barGroups,

            gridData: FlGridData(
              show: true,
              drawHorizontalLine: true,
              drawVerticalLine: false,
              horizontalInterval: stepSize.toDouble(),
              getDrawingHorizontalLine: (value) => FlLine(
                color: isDark
                    ? Colors.grey.shade700.withValues(alpha: 0.5)
                    : Colors.grey.shade400.withValues(alpha: 0.7),
                strokeWidth: 1.0,
                dashArray: [7, 5],
              ),
            ),

            borderData: FlBorderData(
              show: true,
              border: Border(
                left: BorderSide(
                  color: isDark ? Colors.grey[600]! : Colors.grey[400]!,
                  width: 1,
                ),
                bottom: BorderSide(
                  color: isDark ? Colors.grey[600]! : Colors.grey[400]!,
                  width: 1,
                ),
                top: BorderSide.none,
                right: BorderSide.none,
              ),
            ),

            titlesData: FlTitlesData(
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: stepSize.toDouble(),
                  reservedSize: 50,
                  getTitlesWidget: (value, meta) => Text(
                    value.toStringAsFixed(1),
                    style: TextStyle(
                      fontSize: 8,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  getTitlesWidget: (value, meta) {
                    final monthIndex = value.toInt();
                    if (monthQty.containsKey(monthIndex)) {
                      return Text(
                        monthNames[monthIndex],
                        style: TextStyle(
                          fontSize: 8,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ),
              topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
            ),
          ),
        );

      case ChartType.line:
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return LineChart(
          LineChartData(
            minY: 0,
            maxY: roundedMaxY.toDouble(),
            lineBarsData: [
              LineChartBarData(
                spots: lineSpots,
                isCurved: true,
                color: AppStyle.primaryColor,
                barWidth: 3,
              ),
            ],
            gridData: FlGridData(
              show: true,
              drawHorizontalLine: true,
              drawVerticalLine: false,
              horizontalInterval: stepSize.toDouble(),
              getDrawingHorizontalLine: (value) => FlLine(
                color: isDark
                    ? Colors.grey.shade700.withValues(alpha: 0.5)
                    : Colors.grey.shade400.withValues(alpha: 0.7),
                strokeWidth: 1.0,
                dashArray: [7, 5],
              ),
            ),
            borderData: FlBorderData(
              show: true,
              border: Border(
                left: BorderSide(
                  color: isDark ? Colors.grey[600]! : Colors.grey[400]!,
                  width: 1,
                ),
                bottom: BorderSide(
                  color: isDark ? Colors.grey[600]! : Colors.grey[400]!,
                  width: 1,
                ),
                top: BorderSide.none,
                right: BorderSide.none,
              ),
            ),
            titlesData: FlTitlesData(
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: stepSize.toDouble(),
                  getTitlesWidget: (value, meta) {
                    return Text(
                      value.toStringAsFixed(1),
                      style: TextStyle(
                        fontSize: 8,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                      textAlign: TextAlign.center,
                    );
                  },
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval: 1,
                  getTitlesWidget: (value, meta) {
                    final monthIndex = value.toInt();
                    if (monthQty.containsKey(monthIndex)) {
                      return Text(
                        monthNames[monthIndex],
                        style: TextStyle(
                          fontSize: 8,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ),
              topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
            ),
          ),
        );
    }
  }
}
