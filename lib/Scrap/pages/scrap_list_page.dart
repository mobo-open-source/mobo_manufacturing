import 'dart:async';

import 'package:flutter/material.dart';
import '../../shared/widgets/mobo/mobo_theme.dart';
import '../../shared/widgets/mobo/mobo_list_card.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lottie/lottie.dart';
import 'package:mobo_manufacturing_app/Scrap/pages/scrap_detail_page.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import 'package:intl/intl.dart';
import '../../Dashboard/infrastructure/profile_refresh_bus.dart';
import '../../core/company/infrastructure/company_refresh_bus.dart';
import '../../core/company/providers/company_provider.dart';
import '../../core/providers/motion_provider.dart';
import '../../shared/widgets/filter_group_widget.dart';
import '../../shared/widgets/list_kanban_header_widget.dart';
import '../../shared/widgets/skeleton.dart';
import '../bloc/scrap_bloc.dart';
import '../bloc/scrap_event.dart';
import '../bloc/scrap_state.dart';
import '../model/scrap.dart';
import '../service/scrap_service.dart';
import '../../shared/widgets/no_results_empty_state.dart';

/// Main page displaying the list of Scrap items (stock.scrap records).
///
/// Features:
/// - Paginated list with pull-to-refresh
/// - Search bar with live/debounced filtering
/// - Advanced filter & group-by bottom sheet
/// - Grouped view support (by product, location, etc.)
/// - Pagination controls with page range display
/// - Empty/error states with Lottie animations
/// - Navigation to scrap detail page on card tap
class ScrapListPage extends StatefulWidget {
  const ScrapListPage({super.key});

  @override
  State<ScrapListPage> createState() => _ScrapListPageState();
}

class _ScrapListPageState extends State<ScrapListPage> {
  int _currentPage = 0;
  bool _isPaginationLoading = false;
  final TextEditingController _searchController = TextEditingController();
  bool isFilterApplied = false;
  Timer? _debounce;

  // Product dropdown data
  List<Map<String, dynamic>> productItem = [];
  int? selectedProductId;
  Map<String, dynamic>? selectedProduct;

  // UI filter/group badges state
  bool hasFilters = false;
  bool hasGroupBy = false;

  /// Filters offered by the sheet, grouped into the sections it renders as
  /// separate chip rows.
  static const Map<String, Map<String, String>> _filterSections = {
    "Status": {"Draft": "draft", "Done": "done"},
  };

  /// Group-by options. A null `value` is the "None" entry.
  static const Map<String, Map<String, dynamic>> _groupSections = {
    "None": {"value": null},
    "Product": {
      "value": "product",
      "description": "Cluster scrap entries by the product scrapped",
    },
    "Location": {
      "value": "location",
      "description": "Cluster scrap entries by the source location",
    },
    "Scrap Location": {
      "value": "scrap",
      "description": "Cluster scrap entries by the destination scrap location",
    },
    "Transfer": {
      "value": "transfer",
      "description": "Cluster scrap entries by the related transfer",
    },
    "Manufacturing Order": {
      "value": "mo",
      "description": "Cluster scrap entries by the related manufacturing order",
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
    _loadProducts();

    /// The bloc is shared app-wide and outlives this page — the dashboard
    /// disposes the page on every tab switch — so what it holds can be both
    /// empty (after an account change) and stale (a scrap registered from a
    /// manufacturing order never passes through here). `RefreshScrap` refetches
    /// the current page with its filters intact and without emitting
    /// `ScrapLoading`, so the list stays on screen while it runs.
    final bloc = context.read<ScrapBloc>();
    final current = bloc.state;
    if (current is ScrapLoaded) {
      if (current.search?.isNotEmpty ?? false) {
        /// Leaving the tab ends the search. The box is rebuilt empty with this
        /// page, so a list still filtered by the last visit's search would be
        /// showing results for something the box doesn't say. Back to page 0
        /// without it — the bloc keeps the other filters and grouping —
        /// behind the loading state, so the old results don't sit under an
        /// empty box.
        _isPaginationLoading = true;
        bloc.add(const LoadScrapItems(page: 0, search: ''));
      } else {
        bloc.add(const RefreshScrap());
      }
    } else if (bloc.state is ScrapInitial) {
      bloc.add(const LoadScrapItems(page: 0));
    }

    // Live search with debounce
    _searchController.addListener(() {
      final text = _searchController.text;
      if (_debounce?.isActive ?? false) _debounce!.cancel();
      _debounce = Timer(const Duration(milliseconds: 400), () {
        _applyFilters(page: 0, search: text);
      });
    });
  }

  /// Loads [page] — of the new [search] when one is given, otherwise of the
  /// current one. The bloc keeps the filters and grouping.
  void _applyFilters({required int page, String? search}) {
    setState(() {
      _isPaginationLoading = true;
    });
    context.read<ScrapBloc>().add(LoadScrapItems(page: page, search: search));
  }

  /// Loads all available products from Odoo for filter dropdown
  Future<void> _loadProducts() async {
    final odooScrapService = ScrapService();
    await odooScrapService.initializeClient();
    final productResponse = await odooScrapService.loadProduct();

    /// Started from `initState`, and the dashboard disposes this page as soon as
    /// another tab is selected — so the request can outlive the widget.
    if (!mounted) return;

    setState(() {
      productItem = productResponse ?? [];
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  /// Loads a specific page of scrap items
  void _loadPage(int page) {
    setState(() {
      _currentPage = page;
      _isPaginationLoading = true;
    });
    _applyFilters(page: page);
  }

  /// Generates human-readable page range string (e.g. "1-40 / 145")
  String _pageRange(ScrapLoaded state) {
    final start = state.currentPage * ScrapBloc.itemsPerPage + 1;
    final end = (state.currentPage + 1) * ScrapBloc.itemsPerPage;
    return '$start-${end > state.totalCount ? state.totalCount : end}';
  }

  /// Opens the advanced filter & group-by bottom sheet
  void openFilterGroupBySheet(BuildContext context) {
    final bloc = context.read<ScrapBloc>();
    final currentState = bloc.state;

    List<String> tempFilters = [];
    String? tempGroupBy;

    if (currentState is ScrapLoaded) {
      tempFilters = List.from(currentState.statusFilters);
      tempGroupBy = currentState.groupBy;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (context, setDialogState) {
          return FilterGroupWidget(
            title: 'Scrap',
            setDialogState: setDialogState,
            filterMap: _filterSections,
            groupMap: _groupSections,
            tempFilters: tempFilters,
            tempGroupBy: tempGroupBy,
            onGroupByChanged: (value) => tempGroupBy = value,
            onDateUnitChanged: (_) {},
            onClear: () {
              Navigator.pop(context);
              _searchController.clear();
              bloc.add(ClearScrapFilters());
            },
            onSubmit: () {
              bloc.add(
                ApplyScrapFiltersAndGroup(
                  statusFilters: tempFilters,
                  groupBy: tempGroupBy,
                ),
              );
              Navigator.pop(context);
            },
          );
        },
      ),
    );
  }

  /// Builds a centered placeholder with Lottie animation, title, subtitle, and optional action button
  /// Used for empty states and error states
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

  /// Builds the search / filter / pagination header shown above every state.
  ///
  /// [state] is null while the first page is still loading, in which case the
  /// counts and chips are simply empty.
  Widget _buildScrapHeader(ScrapLoaded? state) {
    final total = state?.totalCount ?? 0;
    final page = state?.currentPage ?? _currentPage;

    // Records listed up to and including the current page — drives the
    // "next page" arrow.
    final listed = total == 0
        ? 0
        : ((page + 1) * ScrapBloc.itemsPerPage).clamp(0, total);

    return ListKanbanHeaderWidget(
      title: 'Scrap',
      controller: _searchController,
      selectedFilters: state?.statusFilters ?? const [],
      selectedGroupBy: state?.groupBy,
      groupMap: groupTechnicalNames,
      currentPageCount: state == null ? '0' : _pageRange(state),
      totalCount: '$total',
      displayedCount: listed,
      currentPage: page + 1,
      isSearchLoading: state == null,
      isPaginationLoading: _isPaginationLoading,
      onPressed: () => openFilterGroupBySheet(context),
      onPrevious: page > 0 ? () => _loadPage(page - 1) : () {},
      onNext: listed < total ? () => _loadPage(page + 1) : () {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return BlocConsumer<ScrapBloc, ScrapState>(
      listener: (context, state) {
        if (state is ScrapLoaded) {
          setState(() => _isPaginationLoading = false);
        }
      },
      builder: (context, state) {
        // Loading state (initial or pagination)
        if (state is ScrapLoading || _isPaginationLoading) {
          return Column(
            children: [
              // Keep the counts/chips while paginating — `state` is still the
              // previously loaded page in that case.
              _buildScrapHeader(state is ScrapLoaded ? state : null),

              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: 5,
                  itemBuilder: (_, __) => _buildShimmer(context),
                ),
              ),
            ],
          );
        }

        // Error state
        if (state is ScrapLoaded && state.catchError) {
          return Center(
            child: _buildCenteredLottie(
              lottie: 'assets/Error_404.json',
              title: 'Something went wrong',
              subtitle: 'Tap Retry to refresh',
              isDark: isDark,
              button: RetryButton(
                onPressed: () async {
                  await context.read<CompanyProvider>().initialize();
                  ProfileRefreshBus.notifyProfileRefresh();
                  CompanyRefreshBus.notify();
                },
              ),
            ),
          );
        }
        if (state is ScrapLoaded && state.items.isEmpty) {
          hasFilters = state.statusFilters.isNotEmpty;
          hasGroupBy = (state.groupBy?.isNotEmpty ?? false);

          return Column(
            children: [
              _buildScrapHeader(state),

              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async => _loadPage(0),
                  child: NoResultsEmptyState(
                    emptyTitle: 'No scrap orders found',
                    showClearFilters:
                        hasFilters ||
                        hasGroupBy ||
                        _searchController.text.isNotEmpty,
                    onClearFilters: () {
                      _searchController.clear();
                      context.read<ScrapBloc>().add(ClearScrapFilters());
                    },
                  ),
                ),
              ),
            ],
          );
        }

        // Loaded state with data
        if (state is ScrapLoaded) {
          final items = state.items;
          return Column(
            children: [
              _buildScrapHeader(state),
              Expanded(
                child: state.isGrouped && state.groupedItems.isNotEmpty
                    ? _buildGroupedList(state, isDark)
                    : RefreshIndicator(
                        onRefresh: () async => _loadPage(0),
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
                          itemCount: items.length,
                          itemBuilder: (c, i) => _buildScrapCard(
                            c,
                            items[i],
                            () async => _loadPage(_currentPage),
                          ),
                        ),
                      ),
              ),
            ],
          );
        }
        return const SizedBox();
      },
    );
  }

  /// Builds grouped list view when grouping is active
  Widget _buildGroupedList(ScrapLoaded state, bool isDark) {
    return RefreshIndicator(
      onRefresh: () async =>
          context.read<ScrapBloc>().add(const RefreshScrap()),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: state.groupedItems.length,
        itemBuilder: (context, index) {
          final group = state.groupedItems[index];
          final groupName =
              (group['group'] as String?)?.trim().isNotEmpty == true
              ? group['group']
              : 'None';
          final groupItems = group['items'] as List<ScrapItem>;
          final isExpanded = state.groupExpanded[groupName] ?? true;

          return Container(
            decoration: BoxDecoration(
              color: isDark ? Colors.grey[900] : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.06),
              ),
              boxShadow: [
                if (!isDark)
                  BoxShadow(
                    blurRadius: 16,
                    spreadRadius: 2,
                    offset: const Offset(0, 6),
                    color: Colors.black.withValues(alpha: 0.08),
                  ),
              ],
            ),
            margin: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: [
                InkWell(
                  onTap: () {
                    context.read<ScrapBloc>().add(
                      ToggleGroupExpanded(groupName),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                groupName,
                                style: TextStyle(
                                  color: isDark ? Colors.white : Colors.black87,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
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
                    (item) => _buildScrapCard(
                      context,
                      item,
                      () async =>
                          context.read<ScrapBloc>().add(const RefreshScrap()),
                      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Builds shimmer placeholder for a single scrap list item during loading.
  ///
  /// The shimmer wraps the whole card, so it sweeps over the card as one block
  /// (like the MO and work order lists) instead of over each line inside it.
  /// The rows are only there to give the card the height of a real one.
  Widget _buildShimmer(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: ShimmerPalette.base(context),
      highlightColor: ShimmerPalette.highlight(context),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Container(height: 16, color: Colors.white)),
                const SizedBox(width: 8),
                Container(height: 16, width: 60, color: Colors.white),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              Row(
                children: [
                  const SizedBox(width: 16, height: 16),
                  const SizedBox(width: 4),
                  Expanded(child: Container(height: 14, color: Colors.white)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Builds a tappable card for a single Scrap item
  Widget _buildScrapCard(
    BuildContext context,
    ScrapItem scrap,
    Future<void> Function() refreshScrap, {
    EdgeInsetsGeometry margin = const EdgeInsets.only(bottom: 12),
  }) {
    String statusText;
    Color statusColor;

    switch (scrap.status.toLowerCase()) {
      case 'draft':
        statusText = 'Draft';
        statusColor = StatusColors.orange;
        break;
      case 'done':
        statusText = 'Done';
        statusColor = StatusColors.green;
        break;
      default:
        statusText = scrap.status.toUpperCase();
        statusColor = StatusColors.grey;
    }

    String formattedDate;
    if (scrap.date.isNotEmpty) {
      final rawDate = scrap.date;
      DateTime parsedDate = DateTime.parse("${rawDate}Z").toLocal();
      formattedDate = DateFormat('MM/dd/yyyy HH:mm:ss').format(parsedDate);
    } else {
      formattedDate = 'N/A';
    }
    final motionProvider = Provider.of<MotionProvider>(context, listen: false);

    return MoboListCard(
      margin: margin,
      onTap: () {
        Navigator.of(context).push(
          PageRouteBuilder(
            pageBuilder: (context, animation, secondaryAnimation) =>
                ScrapDetailPage(scrap: scrap, refreshScrap: refreshScrap),
            transitionDuration: motionProvider.reduceMotion
                ? const Duration(milliseconds: 100)
                : const Duration(milliseconds: 300),
            reverseTransitionDuration: motionProvider.reduceMotion
                ? const Duration(milliseconds: 100)
                : const Duration(milliseconds: 300),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  if (motionProvider.reduceMotion) {
                    return FadeTransition(opacity: animation, child: child);
                  }
                  return FadeTransition(opacity: animation, child: child);
                },
          ),
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoboListCardHeader(
            title: scrap.name,
            badges: [StatusColors.buildStatusBadge(statusText, statusColor)],
          ),
          MoboListCardLine('Product: ${scrap.product}', top: 8),
          // Lot/serial is only meaningful for tracked products.
          if (scrap.lot.isNotEmpty)
            MoboListCardLine(
              '${scrap.isSerialTracked ? 'Serial' : 'Lot'}: ${scrap.lot}',
            ),
          MoboListCardLine('Quantity: ${scrap.quantityLabel}'),
          MoboListCardFooter(label: 'Date', value: formattedDate),
        ],
      ),
    );
  }
}
