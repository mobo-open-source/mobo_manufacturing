import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../core/colors/app_colors.dart';
import '../../core/navigation/global_keys.dart';
import 'filters/filter_widgets.dart';
import 'mobo/mobo_theme.dart';

/// A single entry of the view switcher shown inside [ListKanbanHeaderWidget].
class ViewOption {
  /// Value reported back through [ListKanbanHeaderWidget.onViewChanged].
  final String value;

  /// Label shown in the button and the dropdown.
  final String label;

  final IconData icon;

  const ViewOption({
    required this.value,
    required this.label,
    required this.icon,
  });
}

/// A rich header widget for list and Kanban views with integrated search, filters,
/// grouping, and pagination controls.
///
/// This widget serves as the top bar for the list screens. It includes:
/// * Search field with filter button
/// * Active filter & group indicators (as chips)
/// * Pagination controls with page count and navigation arrows
/// * View switcher (List / Kanban / …) via a dropdown pill
///
/// The design is consistent with the rest of the app and fully supports light/dark themes.
class ListKanbanHeaderWidget extends StatelessWidget {
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Tapped on the filter button next to the search field.
  final VoidCallback? onPressed;

  final List<String> selectedFilters;
  final String? selectedGroupBy;

  /// Maps a display name to the group-by value, used to label the group chip.
  final Map<String, String>? groupMap;

  /// Range of the records on screen, e.g. `1-40`.
  final String currentPageCount;
  final String totalCount;

  /// How many records have been listed up to and including this page.
  final int displayedCount;

  /// 1-based page number.
  final int currentPage;

  /// Used for the hint text: "Search by $title".
  final String title;

  final TextEditingController? controller;
  final bool isSearchLoading;

  /// While a page loads the pager stays in place with its arrows disabled, so
  /// a second tap can't start another load; no spinner is shown.
  final bool isPaginationLoading;

  /// Views offered by the switcher. Leave empty to hide the switcher.
  final List<ViewOption> viewOptions;

  /// Currently active view, matched against [ViewOption.value].
  final String? selectedView;
  final ValueChanged<String>? onViewChanged;

  /// Orders the list can be shown in; with none, no sort button is shown. The
  /// [ViewOption.value] of the first is the list's own order.
  final List<ViewOption> sortOptions;
  final String? selectedSort;
  final ValueChanged<String>? onSortChanged;

  const ListKanbanHeaderWidget({
    super.key,
    required this.onNext,
    required this.onPrevious,
    this.onChanged,
    this.onSubmitted,
    this.onPressed,
    required this.selectedFilters,
    this.selectedGroupBy,
    this.groupMap,
    required this.currentPageCount,
    required this.totalCount,
    required this.displayedCount,
    required this.currentPage,
    required this.title,
    this.controller,
    this.isSearchLoading = false,
    this.isPaginationLoading = false,
    this.viewOptions = const [],
    this.selectedView,
    this.onViewChanged,
    this.sortOptions = const [],
    this.selectedSort,
    this.onSortChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final hasFilters = selectedFilters.isNotEmpty;
    final hasGroupBy = (selectedGroupBy?.isNotEmpty ?? false);

    int total = int.tryParse(totalCount) ?? 0;

    String? groupDisplayName;
    if (hasGroupBy) {
      groupDisplayName = _groupTitle(selectedGroupBy!);
    }

    return Column(
      children: [
        Padding(
          // 10 between the search bar and the row under it, as mobo Event.
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),

          child: Row(
            children: [
              Expanded(
                child: _SearchField(
                  controller: controller,
                  isDark: isDark,
                  hintText: 'Search by $title',
                  onChanged: onChanged,
                  onSubmitted: onSubmitted,
                ),
              ),
              const SizedBox(width: 12),
              _FilterButton(isDark: isDark, onTap: onPressed),
            ],
          ),
        ),
        // One line, as mobo Event's toolbar: what the query is (filters,
        // grouping) on the left, taking whatever the controls on the right
        // leave; every control 36px tall and 10px apart. On a phone too
        // narrow for all of them the controls scale down together rather
        // than squeezing the "N Active" pill out or overflowing the row.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SizedBox(
            height: _controlHeight,
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Expanded(
                    // Clipped rather than overflowing on a screen too narrow
                    // even for "1 Active" (under 320dp).
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _filterStatus(
                          isDark,
                          hasFilters: hasFilters,
                          hasGroupBy: hasGroupBy,
                          groupLabel: groupDisplayName ?? 'Group',
                        ),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: math.max(
                        0,
                        constraints.maxWidth -
                            _statusRoom(
                              context,
                              hasFilters: hasFilters,
                              hasGroupBy: hasGroupBy,
                            ),
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (sortOptions.isNotEmpty) ...[
                            const SizedBox(width: _controlGap),
                            _buildSortButton(context, isDark),
                          ],
                          if (viewOptions.isNotEmpty) ...[
                            const SizedBox(width: _controlGap),
                            _buildViewSwitcher(isDark),
                          ],
                          if (displayedCount > 0 ||
                              currentPage > 1 ||
                              displayedCount < total) ...[
                            const SizedBox(width: _controlGap),
                            _pager(isDark, total),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Height of the toolbar's controls (sort, view, counter), as mobo Event's.
  static const double _controlHeight = 36;

  /// Space between two controls of the toolbar, as mobo Event's.
  static const double _controlGap = 10;

  /// What the controls always leave on the left: the whole "N Active" pill,
  /// and beside it at least the Group By pill's icon; a Group By alone gets
  /// room for its icon and a few letters.
  double _statusRoom(
    BuildContext context, {
    required bool hasFilters,
    required bool hasGroupBy,
  }) {
    if (!hasFilters) return hasGroupBy ? 90 : 0;
    final style = DefaultTextStyle.of(context).style.merge(queryPillTextStyle);
    final active = ActiveFiltersPill.widthFor(
      selectedFilters.length,
      style,
      MediaQuery.textScalerOf(context),
    );
    return hasGroupBy ? active + 6 + _controlHeight : active;
  }

  /// What the left of the toolbar says about the query, as mobo Event's: an
  /// explicit "No filters applied" when there is nothing; the black "N Active"
  /// pill; the black Group By pill with its layers icon; or both. The pills
  /// keep their size; only the group's name gives way when the line is full.
  Widget _filterStatus(
    bool isDark, {
    required bool hasFilters,
    required bool hasGroupBy,
    required String groupLabel,
  }) {
    if (!hasFilters && !hasGroupBy) {
      return Text(
        'No filters applied',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white70 : Colors.black.withValues(alpha: 0.7),
        ),
      );
    }
    final Widget status;
    if (!hasGroupBy) {
      status = ActiveFiltersPill(count: selectedFilters.length);
    } else if (!hasFilters) {
      status = Row(
        mainAxisSize: MainAxisSize.min,
        children: [Flexible(child: GroupByPill(label: groupLabel))],
      );
    } else {
      // Both, when the line has room for both names; when it has not, the
      // group pill keeps just its icon (the name is its tooltip) rather than
      // either pill being cut short or shrunk.
      status = LayoutBuilder(
        builder: (context, constraints) {
          final style = DefaultTextStyle.of(
            context,
          ).style.merge(queryPillTextStyle);
          final scaler = MediaQuery.textScalerOf(context);
          final needed =
              ActiveFiltersPill.widthFor(
                selectedFilters.length,
                style,
                scaler,
              ) +
              6 +
              GroupByPill.widthFor(groupLabel, style, scaler);
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ActiveFiltersPill(count: selectedFilters.length),
              const SizedBox(width: 6),
              Flexible(
                child: GroupByPill(
                  label: groupLabel,
                  iconOnly: needed > constraints.maxWidth,
                ),
              ),
            ],
          );
        },
      );
    }
    return status;
  }

  /// The sort menu: a square button that turns the brand colour while the
  /// list is in another order than its own, and a menu of [sortOptions] with
  /// the current one in bold.
  Widget _buildSortButton(BuildContext context, bool isDark) {
    final current = selectedSort ?? sortOptions.first.value;
    final changed = current != sortOptions.first.value;

    // The menu reads as the view switcher's: a white card (the dark popup
    // surface in dark mode), plain black items, the current one in bold.
    final itemColor = isDark ? Colors.white : Colors.black87;
    return PopupMenuButton<String>(
      tooltip: 'Sort',
      position: PopupMenuPosition.under,
      color: isDark ? MoboTheme.darkPopupSurface : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      onSelected: (value) => onSortChanged?.call(value),
      itemBuilder: (context) => [
        for (final option in sortOptions)
          PopupMenuItem<String>(
            value: option.value,
            child: Text(
              option.label,
              style: TextStyle(
                color: itemColor,
                fontWeight: option.value == current
                    ? FontWeight.w700
                    : FontWeight.w400,
              ),
            ),
          ),
      ],
      // The view selector's box, so the two read as a pair.
      child: Container(
        height: _controlHeight,
        width: _controlHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: changed
              ? AppColors.primary
              : (isDark ? Colors.grey[850] : Colors.grey[100]),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: changed
                ? AppColors.primary
                : (isDark ? Colors.grey[700]! : Colors.grey[300]!),
          ),
        ),
        child: HugeIcon(
          icon: HugeIcons.strokeRoundedSorting05,
          size: 18,
          color: changed
              ? Colors.white
              : (isDark ? Colors.white70 : Colors.black87),
        ),
      ),
    );
  }

  /// Resolves the label of the active group-by through [groupMap].
  String _groupTitle(String value) {
    final map = groupMap;
    if (map != null) {
      for (final entry in map.entries) {
        if (entry.value == value) return entry.key;
      }
    }
    return value.replaceAll('_', ' ');
  }

  /// The List/Kanban/… pill on the right of the second row.
  Widget _buildViewSwitcher(bool isDark) {
    return _ViewSwitcherDropdown(
      isDark: isDark,
      viewOptions: viewOptions,
      selectedView: selectedView,
      onViewChanged: onViewChanged,
    );
  }

  /// mobo Event's pagination: the "41-80 / 120" counter pill, then the
  /// prev/next arrows as 32×36 tap targets with a circular ripple. No count
  /// on an empty list and no arrows when everything fits on one page; on a
  /// longer list an arrow with nowhere to go dims to grey and keeps its
  /// place, so a quick second tap never lands on the other one.
  Widget _pager(bool isDark, int total) {
    final paged = currentPage > 1 || displayedCount < total;

    Widget arrow(
      IconData icon,
      bool enabled,
      VoidCallback? onTap,
      String tip,
    ) => Tooltip(
      message: tip,
      child: InkWell(
        onTap: enabled && !isPaginationLoading ? onTap : null,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 32,
          height: _controlHeight,
          child: Center(
            child: HugeIcon(
              icon: icon,
              size: 20,
              color: enabled && !isPaginationLoading
                  ? (isDark ? Colors.white : Colors.black)
                  : (isDark ? Colors.grey[600]! : Colors.grey[400]!),
            ),
          ),
        ),
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (displayedCount > 0)
          PaginationCounterPill(
            text: "$currentPageCount / $totalCount",
            height: _controlHeight,
          ),
        if (paged) ...[
          const SizedBox(width: 4),
          arrow(
            HugeIcons.strokeRoundedArrowLeft01,
            currentPage > 1,
            onPrevious,
            'Previous page',
          ),
          arrow(
            HugeIcons.strokeRoundedArrowRight01,
            displayedCount < total,
            onNext,
            'Next page',
          ),
        ],
      ],
    );
  }
}

/// The search box of [ListKanbanHeaderWidget].
///
/// Its own [State] for two things a stateless header can't do:
///
/// * **Clear button.** Shown only while there is text to clear. `onChanged` is
///   not fired by a programmatic `controller.clear()`, so it is called by hand —
///   otherwise the list would keep showing the results of the old search.
/// * **No focus on return.** A route remembers which field was focused and hands
///   focus back to it when it becomes visible again, so searching, opening a
///   record and pressing back would pop the keyboard up over the list. The field
///   lets go of focus the moment another page starts covering it.
class _SearchField extends StatefulWidget {
  final TextEditingController? controller;
  final bool isDark;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  const _SearchField({
    required this.controller,
    required this.isDark,
    required this.hintText,
    required this.onChanged,
    required this.onSubmitted,
  });

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> with RouteAware {
  final FocusNode _focusNode = FocusNode();

  /// Only created when the caller didn't pass a controller, so the clear button
  /// still has a text to watch and to clear.
  TextEditingController? _ownController;
  ModalRoute<void>? _route;

  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    // The focus ring follows the focus.
    _focusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ModalRoute<void>? route = ModalRoute.of(context);
    if (route == _route) return;
    routeObserver.unsubscribe(this);
    _route = route;
    if (route != null) routeObserver.subscribe(this, route);
  }

  /// Called synchronously from the push, while the field still holds focus —
  /// after that the new route's scope takes it and the field can no longer be
  /// unfocused in a way the route won't undo when it pops.
  @override
  void didPushNext() => _focusNode.unfocus();

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _ownController?.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
  }

  /// mobo Event's search bar: a 48px card with a soft shadow, no border at
  /// rest (a 1px grey one in dark mode) and a 2px brand ring on focus. The
  /// icon and the input are laid out by a Row rather than `prefixIcon`, so
  /// they share one centre line.
  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final focused = _focusNode.hasFocus;
    final iconColor = MoboTheme.hintColor(isDark);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.control),
        boxShadow: MoboTheme.search,
      ),
      child: SizedBox(
        height: 48,
        // A bare DecoratedBox, not a Container: a Container given a border
        // pads its child by the border's width, so the contents would shift
        // when the ring thickens on focus.
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[850] : Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.control),
            border: Border.all(
              color: focused
                  ? MoboTheme.primaryColor
                  : MoboTheme.restingBorderColor(isDark),
              width: focused ? 2 : 1,
            ),
          ),
          child: GestureDetector(
            // The gaps and the icon focus the field too.
            behavior: HitTestBehavior.opaque,
            onTap: _focusNode.requestFocus,
            child: Row(
              children: [
                const SizedBox(width: 14),
                Icon(Icons.search, size: 22, color: iconColor),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    onChanged: widget.onChanged,
                    onSubmitted: widget.onSubmitted,
                    textInputAction: TextInputAction.search,
                    cursorColor: MoboTheme.primaryColor,
                    style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF1E1E1E),
                      fontWeight: FontWeight.w400,
                      fontSize: 15,
                    ),
                    decoration: InputDecoration(
                      hintText: widget.hintText,
                      hintStyle: TextStyle(
                        color: iconColor,
                        fontWeight: FontWeight.w400,
                        fontSize: 15,
                      ),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isDense: true,
                      isCollapsed: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _controller,
                  builder: (context, value, _) => value.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          tooltip: 'Clear search',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                          ),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.clear_rounded,
                            color: iconColor,
                            size: 18,
                          ),
                          onPressed: _clear,
                        ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The square filter button beside the search field: the field's twin — same
/// radius, shadow and resting outline — with mobo Event's funnel.
class _FilterButton extends StatelessWidget {
  final bool isDark;
  final VoidCallback? onTap;

  const _FilterButton({required this.isDark, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.control),
        boxShadow: MoboTheme.search,
      ),
      child: Material(
        color: isDark ? Colors.grey[850] : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          side: MoboTheme.restingBorderSide(isDark),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              Icons.filter_alt_outlined,
              size: 22,
              semanticLabel: 'Filter & Group By',
              color: isDark ? Colors.white70 : const Color(0xFF5F5F5F),
            ),
          ),
        ),
      ),
    );
  }
}

/// The "List ⌄" view switcher, as mobo Event's: a 36px grey box with the
/// view's icon, its name and a chevron, opening a menu of the views with the
/// current one in bold.
class _ViewSwitcherDropdown extends StatelessWidget {
  final bool isDark;
  final List<ViewOption> viewOptions;
  final String? selectedView;
  final Function(String)? onViewChanged;

  const _ViewSwitcherDropdown({
    required this.isDark,
    required this.viewOptions,
    required this.selectedView,
    required this.onViewChanged,
  });

  @override
  Widget build(BuildContext context) {
    final active = viewOptions.firstWhere(
      (option) => option.value == selectedView,
      orElse: () => viewOptions.first,
    );
    final textColor = MoboTheme.textPrimaryOn(isDark);
    final itemColor = isDark ? Colors.white : Colors.black87;

    return PopupMenuButton<String>(
      tooltip: 'Change view',
      initialValue: active.value,
      position: PopupMenuPosition.under,
      color: isDark ? MoboTheme.darkPopupSurface : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      onSelected: (value) => onViewChanged?.call(value),
      itemBuilder: (context) => [
        for (final option in viewOptions)
          PopupMenuItem<String>(
            value: option.value,
            child: Row(
              children: [
                Icon(option.icon, size: 20, color: itemColor),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    option.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      // Bold marks the current choice, not a colour change.
                      fontWeight: option.value == active.value
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: itemColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: ListKanbanHeaderWidget._controlHeight,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[850] : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(active.icon, size: 18, color: textColor),
            const SizedBox(width: 8),
            Text(
              active.label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: MoboTheme.secondaryLabelColor(isDark),
            ),
          ],
        ),
      ),
    );
  }
}
