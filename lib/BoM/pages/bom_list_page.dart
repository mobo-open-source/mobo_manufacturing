import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../core/providers/motion_provider.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/filter_group_widget.dart';
import '../../shared/widgets/list_kanban_header_widget.dart';
import '../../shared/widgets/snackbar.dart';
import '../bloc/bom_bloc.dart';
import '../bloc/bom_event.dart';
import '../bloc/bom_state.dart';
import '../model/bom_models.dart';
import '../service/bom_service.dart';
import '../widgets/bom_card.dart';
import '../widgets/bom_shimmer.dart';
import '../widgets/bom_state_view.dart';
import 'bom_detail_page.dart';
import 'bom_form_page.dart';
import '../../shared/widgets/no_results_empty_state.dart';

/// The Bill of Materials tab: a searchable, filterable, paged list of the
/// bills of materials, with a button to create one.
///
/// Features:
/// - Search over reference, product and component, with debounce
/// - Filter by type and archived status, group by product / type / unit
/// - Paging, pull to refresh, shimmer while loading
/// - An error state with *Retry* that also retries by itself when the device
///   comes back online, and a strip while it is offline
/// - Opens the detail screen on a tap; creating needs `mrp.group_mrp_manager`
class BomListPage extends StatefulWidget {
  /// Replaces the default service in tests.
  final BomService? service;

  const BomListPage({super.key, this.service});

  @override
  State<BomListPage> createState() => _BomListPageState();
}

class _BomListPageState extends State<BomListPage> {
  late final BomService _service = widget.service ?? BomService();
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;

  // From the last visit when there was one: see `BomService.lastCapabilities`.
  BomCapabilities _capabilities =
      BomService.lastCapabilities ?? const BomCapabilities();

  /// Technical name → label of the type filters, until the server's own types
  /// arrive.
  Map<String, String> _typeFilters = const {
    'Manufacturing': 'normal',
    'Kit': 'phantom',
  };

  /// Group-by options. A null `value` is the "None" entry.
  static const Map<String, Map<String, dynamic>> _groupSections = {
    'None': {'value': null},
    'Product': {
      'value': 'product',
      'description': 'Cluster bills of materials by the product they make',
    },
    'BoM Type': {
      'value': 'type',
      'description': 'Cluster bills of materials by manufacture or kit',
    },
    'Unit': {
      'value': 'uom',
      'description': 'Cluster bills of materials by unit of measure',
    },
  };

  /// Label → technical name, for the group chip in the header.
  static final Map<String, String> _groupNames = {
    for (final entry in _groupSections.entries)
      if (entry.value['value'] case final String value) entry.key: value,
  };

  @override
  void initState() {
    super.initState();
    _loadCapabilities();

    /// The bloc is shared app-wide and outlives this page — the dashboard
    /// disposes the page on every tab switch — so what it holds can be empty
    /// (after an account change) or stale (a bill of materials changed
    /// elsewhere). The page therefore asks for what it needs on opening.
    final bloc = context.read<BomBloc>();
    final state = bloc.state;
    if (state is BomInitial) {
      bloc.add(const BomStarted());
    } else if (state.query.search.isNotEmpty) {
      // Leaving the tab ends the search: the box is rebuilt empty with this
      // page, so a list still filtered by the last visit's search would show
      // results for something the box doesn't say.
      bloc.add(const BomSearchChanged(''));
    } else {
      // Refreshes behind the rows already shown; on a failed or loading state
      // it simply loads again.
      bloc.add(const BomRefreshed());
    }

    _searchController.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 400), () {
        if (!mounted) return;
        final text = _searchController.text.trim();
        if (text == context.read<BomBloc>().state.query.search) return;
        context.read<BomBloc>().add(BomSearchChanged(text));
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// What the user may do, and the types the server defines. Best effort: the
  /// list works without them (nothing is hidden that the server would allow).
  Future<void> _loadCapabilities() async {
    try {
      final capabilities = await _service.capabilities();
      final schema = await _service.schema();
      if (!mounted) return;
      setState(() {
        _capabilities = capabilities;
        _typeFilters = {
          for (final entry in schema.typeOptions.entries)
            bomTypeLabel(entry.key): entry.key,
        };
      });
    } catch (_) {
      // The list shows its own error; there is nothing more to say here.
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

  Future<void> _openDetail(BomItem bom) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(_route(BomDetailPage(bomId: bom.id, service: _service)));
    if (changed == true && mounted) {
      context.read<BomBloc>().add(const BomRefreshed());
    }
  }

  Future<void> _create() async {
    final result = await Navigator.of(
      context,
    ).push<BomSaveResult>(_route(BomFormPage(service: _service)));
    if (result == null || !mounted) return;

    context.read<BomBloc>().add(const BomRefreshed());
    CustomSnackbar.showSuccess(context, 'Bill of Materials created');
    // Lands on what was just made, as Odoo does after saving.
    final changed = await Navigator.of(
      context,
    ).push<bool>(_route(BomDetailPage(bomId: result.id, service: _service)));
    if (changed == true && mounted) {
      context.read<BomBloc>().add(const BomRefreshed());
    }
  }

  /// Pulls the list again and completes when the fetch has finished, which is
  /// what stops the refresh spinner.
  Future<void> _refresh() {
    final done = Completer<void>();
    context.read<BomBloc>().add(BomRefreshed(done: done));
    return done.future;
  }

  void _loadPage(int page) =>
      context.read<BomBloc>().add(BomPageRequested(page));

  /// `1-40` for the first page of 145 results.
  String _pageRange(BomQuery query, int total) {
    final start = query.page * BomService.pageSize + 1;
    final end = (query.page + 1) * BomService.pageSize;
    return '$start-${end > total ? total : end}';
  }

  void _openFilterSheet() {
    final bloc = context.read<BomBloc>();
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
            title: 'Bill of Materials',
            setDialogState: setSheetState,
            filterMap: {
              'Type': _typeFilters,
              'Status': const {'Archived': 'archived'},
            },
            groupMap: _groupSections,
            tempFilters: tempFilters,
            tempGroupBy: tempGroupBy,
            onGroupByChanged: (value) => tempGroupBy = value,
            onDateUnitChanged: (_) {},
            onClear: () {
              Navigator.pop(sheetContext);
              bloc.add(const BomFiltersCleared());
            },
            onSubmit: () {
              bloc.add(
                BomFiltersApplied(
                  types: [
                    for (final filter in tempFilters)
                      if (_typeFilters.values.contains(filter)) filter,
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
  Widget _header(BomState state) {
    final loaded = state is BomLoaded
        ? state
        : (state is BomLoading ? state.previous : null);
    final query = state.query;
    final total = loaded?.total ?? 0;
    final listed = total == 0
        ? 0
        : ((query.page + 1) * BomService.pageSize).clamp(0, total);

    return ListKanbanHeaderWidget(
      title: 'Bill of Materials',
      controller: _searchController,
      selectedFilters: query.filterKeys,
      selectedGroupBy: query.groupBy,
      groupMap: _groupNames,
      currentPageCount: loaded == null ? '0' : _pageRange(query, total),
      totalCount: '$total',
      displayedCount: listed,
      currentPage: query.page + 1,
      isSearchLoading: state is BomLoading && loaded == null,
      isPaginationLoading: state is BomLoading,
      onPressed: _openFilterSheet,
      onPrevious: query.page > 0 ? () => _loadPage(query.page - 1) : () {},
      onNext: listed < total ? () => _loadPage(query.page + 1) : () {},
    );
  }

  @override
  Widget build(BuildContext context) {
    return ConnectivityBanner(
      // A list that failed offline loads again by itself when the connection
      // is back, instead of waiting for a tap on Retry.
      onReconnected: () {
        final bloc = context.read<BomBloc>();
        if (bloc.state is BomFailure) bloc.add(const BomRetried());
      },
      child: BlocConsumer<BomBloc, BomState>(
        listenWhen: (previous, current) =>
            current is BomLoaded &&
            current.refreshError != null &&
            current.refreshFailures !=
                (previous is BomLoaded ? previous.refreshFailures : 0),
        listener: (context, state) {
          final reason = state is BomLoaded ? state.refreshError : null;
          if (reason != null) CustomSnackbar.showError(context, reason);
        },
        builder: (context, state) {
          final isDark = Theme.of(context).brightness == Brightness.dark;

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
                    key: const ValueKey('createBom'),
                    tooltip: 'Create Bill of Materials',
                    onPressed: _create,
                    child: Icon(HugeIcons.strokeRoundedPlusSign, size: 18),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _body(BuildContext context, BomState state, bool isDark) {
    if (state is BomInitial || state is BomLoading) {
      return const BomListShimmer();
    }

    // Centred and not scrollable: there is nothing to scroll, and the button
    // is what moves things along.
    if (state is BomFailure) {
      return BomStateView.error(
        message: state.message,
        onAction: () => context.read<BomBloc>().add(const BomRetried()),
      );
    }

    if (state is! BomLoaded) return const BomListShimmer();
    final loaded = state;

    if (loaded.items.isEmpty) {
      final narrowed =
          loaded.query.hasFilters || loaded.query.search.isNotEmpty;
      return RefreshIndicator(
        onRefresh: _refresh,
        child: NoResultsEmptyState(
          emptyTitle: 'No bills of materials yet',
          emptyMessage: _capabilities.canManage
              ? 'Tap + to create the first one'
              : null,
          showClearFilters: narrowed,
          onClearFilters: () {
            _searchController.clear();
            context.read<BomBloc>().add(const BomFiltersCleared());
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
              itemBuilder: (context, index) => BomCard(
                bom: loaded.items[index],
                showCompany: _capabilities.isMultiCompany,
                onTap: () => _openDetail(loaded.items[index]),
              ),
            ),
    );
  }

  Widget _groupedList(BuildContext context, BomLoaded state, bool isDark) {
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
                onTap: () =>
                    context.read<BomBloc>().add(BomGroupToggled(group.name)),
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
                              'bill${group.items.length == 1 ? '' : 's'} '
                              'of materials',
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
                for (final bom in group.items)
                  BomCard(
                    bom: bom,
                    showCompany: _capabilities.isMultiCompany,
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    onTap: () => _openDetail(bom),
                  ),
            ],
          ),
        );
      },
    );
  }
}
