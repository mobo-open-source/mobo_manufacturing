import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../BoM/widgets/bom_shimmer.dart';
import '../../BoM/widgets/bom_state_view.dart';
import '../../DashboardHome/model/dashboard_models.dart' show DashboardLink;
import '../../shared/navigation/app_page_route.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/filter_group_widget.dart';
import '../../shared/widgets/list_kanban_header_widget.dart';
import '../../shared/widgets/snackbar.dart';
import '../bloc/work_center_bloc.dart';
import '../bloc/work_center_event.dart';
import '../bloc/work_center_state.dart';
import '../model/work_center_models.dart';
import '../service/work_center_service.dart';
import '../widgets/work_center_card.dart';
import 'work_center_detail_page.dart';
import 'work_center_form_page.dart';
import '../../shared/widgets/safe_scaffold.dart';
import '../../shared/widgets/no_results_empty_state.dart';

/// The app's page route ([AppPageRoute]): a fade that honours *reduce
/// motion* — and still works where the setting is not provided — and, on iOS,
/// the slide with its back swipe. Used by the dashboard's cards too.
Route<T> workCenterRoute<T>(BuildContext context, Widget page) =>
    AppPageRoute<T>.of(context, page);

/// The Work Centers screen: a searchable, filterable, paged list of the work
/// centers, with a button to create one — opened from the dashboard's *View
/// all*.
///
/// Features:
/// - Search over name and code, with debounce
/// - Filter by tag and archived; group by company (when there are several)
/// - Paging, pull to refresh, placeholder blocks while loading
/// - An error state with *Retry* that also retries by itself when the device
///   comes back online, and a strip while it is offline
/// - Opens the detail screen on a tap; creating needs `mrp.group_mrp_manager`
///
/// The screen owns its list: it is created when the screen opens and goes with
/// it, so there is nothing to reset when the account changes.
class WorkCentersPage extends StatefulWidget {
  /// Replaces the default service in tests.
  final WorkCenterService? service;

  /// Opens work orders on the screen that opened this one (the dashboard): the
  /// link says which work center and which orders. Without it the detail has
  /// no button to them.
  final ValueChanged<DashboardLink>? onOpenWorkOrders;

  const WorkCentersPage({super.key, this.service, this.onOpenWorkOrders});

  @override
  State<WorkCentersPage> createState() => _WorkCentersPageState();
}

class _WorkCentersPageState extends State<WorkCentersPage> {
  late final WorkCenterService _service = widget.service ?? WorkCenterService();
  late final WorkCenterBloc _bloc = WorkCenterBloc(_service)
    ..add(const WorkCentersStarted());

  @override
  void dispose() {
    _bloc.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: _bloc,
      child: _WorkCenterListView(
        service: _service,
        onOpenWorkOrders: widget.onOpenWorkOrders,
      ),
    );
  }
}

class _WorkCenterListView extends StatefulWidget {
  final WorkCenterService service;
  final ValueChanged<DashboardLink>? onOpenWorkOrders;

  const _WorkCenterListView({
    required this.service,
    required this.onOpenWorkOrders,
  });

  @override
  State<_WorkCenterListView> createState() => _WorkCenterListViewState();
}

class _WorkCenterListViewState extends State<_WorkCenterListView> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;

  WorkCenterCapabilities _capabilities = const WorkCenterCapabilities();

  /// The tags the filter sheet offers, once they have been read.
  List<WorkCenterTag> _tags = const [];

  /// Group-by options. A null `value` is the "None" entry.
  Map<String, Map<String, dynamic>> get _groupSections => {
    'None': {'value': null},
    if (_capabilities.isMultiCompany)
      'Company': {
        'value': 'company',
        'description': 'Cluster work centers by their company',
      },
  };

  /// Label → technical name, for the group chip in the header.
  Map<String, String> get _groupNames => {
    for (final entry in _groupSections.entries)
      if (entry.value['value'] case final String value) entry.key: value,
  };

  @override
  void initState() {
    super.initState();
    _loadExtras();

    _searchController.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 400), () {
        if (!mounted) return;
        final text = _searchController.text.trim();
        if (text == context.read<WorkCenterBloc>().state.query.search) return;
        context.read<WorkCenterBloc>().add(WorkCentersSearchChanged(text));
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// What the user may do and the tags to filter by. Best effort: the list
  /// works without them (nothing is hidden that the server would allow).
  Future<void> _loadExtras() async {
    try {
      final capabilities = await widget.service.capabilities();
      if (mounted) setState(() => _capabilities = capabilities);
    } catch (_) {
      // The list shows its own error; there is nothing more to say here.
    }
    try {
      final tags = await widget.service.allTags();
      if (mounted) setState(() => _tags = tags);
    } catch (_) {
      // The tag filter simply is not offered.
    }
  }

  void _refreshList() =>
      context.read<WorkCenterBloc>().add(const WorkCentersRefreshed());

  Future<void> _openDetail(WorkCenterItem center) async {
    final changed = await Navigator.of(context).push<bool>(
      workCenterRoute(
        context,
        WorkCenterDetailPage(
          workCenterId: center.id,
          service: widget.service,
          onOpenWorkOrders: widget.onOpenWorkOrders,
        ),
      ),
    );
    if (changed == true && mounted) _refreshList();
  }

  Future<void> _create() async {
    final result = await Navigator.of(context).push<WorkCenterSaveResult>(
      workCenterRoute(context, WorkCenterFormPage(service: widget.service)),
    );
    if (result == null || !mounted) return;

    _refreshList();
    CustomSnackbar.showSuccess(context, 'Work center created');
    // Lands on what was just made, as Odoo does after saving.
    final changed = await Navigator.of(context).push<bool>(
      workCenterRoute(
        context,
        WorkCenterDetailPage(
          workCenterId: result.id,
          service: widget.service,
          onOpenWorkOrders: widget.onOpenWorkOrders,
        ),
      ),
    );
    if (changed == true && mounted) _refreshList();
  }

  /// Pulls the list again and completes when the fetch has finished, which is
  /// what stops the refresh spinner.
  Future<void> _refresh() {
    final done = Completer<void>();
    context.read<WorkCenterBloc>().add(WorkCentersRefreshed(done: done));
    return done.future;
  }

  void _loadPage(int page) =>
      context.read<WorkCenterBloc>().add(WorkCentersPageRequested(page));

  /// `1-40` for the first page of 145 results.
  String _pageRange(WorkCenterQuery query, int total) {
    final start = query.page * WorkCenterService.pageSize + 1;
    final end = (query.page + 1) * WorkCenterService.pageSize;
    return '$start-${end > total ? total : end}';
  }

  /// The prefix of a tag among the sheet's choices (`tag:12`).
  static const String _tagPrefix = 'tag:';

  void _openFilterSheet() {
    final bloc = context.read<WorkCenterBloc>();
    final query = bloc.state.query;

    final tempFilters = <String>[...query.filterKeys];
    String? tempGroupBy = query.groupBy;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          return FilterGroupWidget(
            title: 'Work Centers',
            setDialogState: setSheetState,
            filterMap: {
              if (_tags.isNotEmpty)
                'Tag': {
                  for (final tag in _tags) tag.name: '$_tagPrefix${tag.id}',
                },
              'Archive': const {'Archived': 'archived'},
            },
            groupMap: _groupSections,
            tempFilters: tempFilters,
            tempGroupBy: tempGroupBy,
            onGroupByChanged: (value) => tempGroupBy = value,
            onDateUnitChanged: (_) {},
            onClear: () {
              Navigator.pop(sheetContext);
              bloc.add(const WorkCentersFiltersCleared());
            },
            onSubmit: () {
              bloc.add(
                WorkCentersFiltersApplied(
                  tagIds: [
                    for (final filter in tempFilters)
                      if (filter.startsWith(_tagPrefix))
                        ?int.tryParse(filter.substring(_tagPrefix.length)),
                  ],
                  archivedOnly: tempFilters.contains('archived'),
                  groupBy: tempGroupBy,
                ),
              );
              Navigator.pop(sheetContext);
            },
          );
        },
      ),
    );
  }

  /// The search / filter / paging header shown above every state.
  Widget _header(WorkCenterListState state) {
    final loaded = state is WorkCenterListLoaded
        ? state
        : (state is WorkCenterListLoading ? state.previous : null);
    final query = state.query;
    final total = loaded?.total ?? 0;
    final listed = total == 0
        ? 0
        : ((query.page + 1) * WorkCenterService.pageSize).clamp(0, total);

    return ListKanbanHeaderWidget(
      title: 'Work Centers',
      controller: _searchController,
      selectedFilters: query.filterKeys,
      selectedGroupBy: query.groupBy,
      groupMap: _groupNames,
      currentPageCount: loaded == null ? '0' : _pageRange(query, total),
      totalCount: '$total',
      displayedCount: listed,
      currentPage: query.page + 1,
      isSearchLoading: state is WorkCenterListLoading && loaded == null,
      isPaginationLoading: state is WorkCenterListLoading,
      onPressed: _openFilterSheet,
      onPrevious: query.page > 0 ? () => _loadPage(query.page - 1) : () {},
      onNext: listed < total ? () => _loadPage(query.page + 1) : () {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SafeScaffold(
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        title: Text(
          'Work Centers',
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
      ),
      body: ConnectivityBanner(
        // A list that failed offline loads again by itself when the connection
        // is back, instead of waiting for a tap on Retry.
        onReconnected: () {
          final bloc = context.read<WorkCenterBloc>();
          if (bloc.state is WorkCenterListFailure) {
            bloc.add(const WorkCentersRetried());
          }
        },
        child: BlocConsumer<WorkCenterBloc, WorkCenterListState>(
          listenWhen: (previous, current) =>
              current is WorkCenterListLoaded &&
              current.refreshError != null &&
              current.refreshFailures !=
                  (previous is WorkCenterListLoaded
                      ? previous.refreshFailures
                      : 0),
          listener: (context, state) {
            final reason = state is WorkCenterListLoaded
                ? state.refreshError
                : null;
            if (reason != null) CustomSnackbar.showError(context, reason);
          },
          builder: (context, state) {
            return Stack(
              children: [
                Column(
                  children: [
                    _header(state),
                    Expanded(child: _body(context, state, isDark)),
                  ],
                ),
                if (_capabilities.canManage)
                  Positioned(
                    bottom: 16,
                    right: 16,
                    child: FloatingActionButton(
                      key: const ValueKey('createWorkCenter'),
                      tooltip: 'Create Work Center',
                      onPressed: _create,
                      child: Icon(HugeIcons.strokeRoundedPlusSign, size: 18),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _body(BuildContext context, WorkCenterListState state, bool isDark) {
    if (state is WorkCenterListInitial || state is WorkCenterListLoading) {
      return const BomListShimmer();
    }

    // Centred and not scrollable: there is nothing to scroll, and the button
    // is what moves things along.
    if (state is WorkCenterListFailure) {
      return BomStateView.error(
        message: state.message,
        onAction: () =>
            context.read<WorkCenterBloc>().add(const WorkCentersRetried()),
      );
    }

    if (state is! WorkCenterListLoaded) return const BomListShimmer();
    final loaded = state;

    if (loaded.items.isEmpty) {
      final narrowed =
          loaded.query.hasFilters || loaded.query.search.isNotEmpty;
      return RefreshIndicator(
        onRefresh: _refresh,
        child: NoResultsEmptyState(
          emptyTitle: 'No work centers yet',
          emptyMessage: _capabilities.canManage
              ? 'Tap + to create the first one'
              : null,
          showClearFilters: narrowed,
          onClearFilters: () {
            _searchController.clear();
            context.read<WorkCenterBloc>().add(
              const WorkCentersFiltersCleared(),
            );
          },
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: loaded.query.isGrouped
          ? _groupedList(context, loaded, isDark)
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              // Room for the create button, so it never covers the last card.
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
              itemCount: loaded.items.length,
              itemBuilder: (context, index) => WorkCenterCard(
                center: loaded.items[index],
                showCompany: _capabilities.isMultiCompany,
                onTap: () => _openDetail(loaded.items[index]),
              ),
            ),
    );
  }

  Widget _groupedList(
    BuildContext context,
    WorkCenterListLoaded state,
    bool isDark,
  ) {
    final groups = state.groups;

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final group = groups[index];
        final isExpanded = state.groupExpanded[group.name] ?? true;

        return Container(
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[900] : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06),
            ),
          ),
          margin: const EdgeInsets.only(bottom: 12),
          child: Column(
            children: [
              InkWell(
                onTap: () => context.read<WorkCenterBloc>().add(
                  WorkCentersGroupToggled(group.name),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              group.name,
                              style: TextStyle(
                                color: isDark ? Colors.white : Colors.black87,
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${group.items.length} '
                              'work center${group.items.length == 1 ? '' : 's'}',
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
                for (final center in group.items)
                  WorkCenterCard(
                    center: center,
                    showCompany: _capabilities.isMultiCompany,
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    onTap: () => _openDetail(center),
                  ),
            ],
          ),
        );
      },
    );
  }
}
