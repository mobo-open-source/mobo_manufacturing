import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import 'calendar_date_picker.dart';
import 'filters/filter_widgets.dart';
import 'mobo/mobo_button.dart';
import 'mobo/mobo_theme.dart';

/// A comprehensive bottom sheet-style widget for filtering and grouping data.
///
/// This widget provides a tabbed interface with two main sections:
/// - **Filter Tab**: Allows users to apply multiple filters (including date pickers)
/// - **Group By Tab**: Allows users to select grouping options with optional date units
///
/// It includes active filter chips, a searchable/filterable UI, date selection support,
/// and bottom action buttons (Clear All + Apply).
///
/// Designed to be used inside a modal bottom sheet or dialog with `setDialogState`
/// for state management.
///
/// Data shapes:
/// * [filterMap] — section title → `{visible label: technical name}`. A section
///   titled `"Date"` renders date pickers instead of chips.
/// * [groupMap] — visible label → `{'value': tech?, 'description': String?,
///   'hasUnits': bool}`. A `null` value marks the "None" option and is followed
///   by a divider; `hasUnits: true` reveals the [dateUnits] sub-options.
class FilterGroupWidget extends StatefulWidget {
  final String title;
  final VoidCallback onClear;
  final VoidCallback onSubmit;
  final List<String> tempFilters;
  final String? tempGroupBy;
  final String? tempDateUnit;
  final Function(void Function()) setDialogState;
  final Map<String, Map<String, String>> filterMap;
  final Map<String, Map<String, dynamic>> groupMap;
  final Map<String, String>? dateUnits;

  final Function(String?) onGroupByChanged;
  final Function(String?) onDateUnitChanged;

  final Map<String, DateTime>? tempSelectedDates;

  /// The tallest the sheet may be, as a fraction of the screen.
  ///
  /// The sheet is only as tall as what it shows — a list with two short filter
  /// sections gets a short sheet, not one with most of it empty — and scrolls
  /// inside this limit when there is more than fits.
  final double maxHeightFactor;

  const FilterGroupWidget({
    super.key,
    required this.title,
    required this.onClear,
    required this.onSubmit,
    required this.tempFilters,
    this.tempGroupBy,
    this.tempDateUnit,
    required this.setDialogState,
    required this.filterMap,
    required this.groupMap,
    this.dateUnits,
    required this.onGroupByChanged,
    required this.onDateUnitChanged,
    this.tempSelectedDates,
    this.maxHeightFactor = 0.8,
  });

  @override
  State<FilterGroupWidget> createState() => _FilterGroupWidgetState();
}

class _FilterGroupWidgetState extends State<FilterGroupWidget>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  int _currentTab = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index != _currentTab) {
        setState(() {
          _currentTab = _tabController.index;
        });
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  /// The date filter [tech] as the chips show it: its label, with the picked
  /// day once there is one.
  String _dateLabel(String label, String tech) {
    final date = widget.tempSelectedDates?[tech];
    if (date == null) return label;
    return '$label: ${date.day}/${date.month}/${date.year}';
  }

  Future<void> _pickDate(
    String tech,
    Map<String, String> section,
    bool isDark,
  ) async {
    final picked = await CustomDatePicker.show(
      context: context,
      isDark: isDark,
      initialDate: widget.tempSelectedDates?[tech],
    );
    if (picked == null) return;
    widget.setDialogState(() {
      widget.tempSelectedDates?[tech] = picked;
      // One date per section: picking another replaces it.
      widget.tempFilters
        ..removeWhere((e) => section.values.contains(e))
        ..add(tech);
    });
  }

  void _toggle(String tech) {
    widget.setDialogState(() {
      if (!widget.tempFilters.remove(tech)) widget.tempFilters.add(tech);
    });
  }

  /// Every filter that is on, as the Active Filters chips list it: its label
  /// → its technical name.
  Map<String, String> _activeFilters() {
    final active = <String, String>{};
    widget.filterMap.forEach((section, filters) {
      filters.forEach((label, tech) {
        if (!widget.tempFilters.contains(tech)) return;
        active[section == 'Date' ? _dateLabel(label, tech) : label] = tech;
      });
    });
    return active;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;

    return Padding(
      // Lifted by the keyboard, so both buttons stay reachable.
      padding: EdgeInsets.only(bottom: keyboard),
      child: Container(
        // As tall as its content, up to the limit: no empty space under a
        // short list of filters.
        constraints: BoxConstraints(
          maxHeight: (media.size.height - keyboard) * widget.maxHeightFactor,
        ),
        decoration: BoxDecoration(
          color: isDark ? MoboTheme.darkSurface : Colors.grey[50],
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
        // One side inset for everything in the sheet — title, tabs, chips,
        // headings, Group By rows and footer all start on the same line.
        padding: const EdgeInsets.symmetric(
          horizontal: FilterSectionTitle.inset,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(isDark),
              // Only the selected tab is built, and the sheet follows its
              // height: it glides to the other tab's size instead of keeping
              // the taller one's.
              Flexible(
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeInOut,
                  alignment: Alignment.topCenter,
                  child: SingleChildScrollView(
                    child: KeyedSubtree(
                      key: ValueKey(_currentTab),
                      child: _currentTab == 0
                          ? _filterTab(isDark)
                          : _groupByTab(isDark),
                    ),
                  ),
                ),
              ),
              _footer(isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(bool isDark) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Drag handle.
        Center(
          child: Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(top: 12, bottom: 8),
            decoration: BoxDecoration(
              color: isDark ? Colors.grey[700] : Colors.grey[300],
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                'Filter & Group By',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : MoboTheme.dark,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Close',
              onPressed: () {
                widget.setDialogState(() => widget.tempFilters.clear());
                Navigator.of(context).pop();
              },
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedCancel01,
                color: isDark ? Colors.white : MoboTheme.dark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[850] : Colors.grey[100],
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: TabBar(
            controller: _tabController,
            indicator: BoxDecoration(
              color: MoboTheme.primaryColor,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            indicatorPadding: const EdgeInsets.all(4),
            indicatorSize: TabBarIndicatorSize.tab,
            dividerColor: Colors.transparent,
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            labelColor: Colors.white,
            unselectedLabelColor: isDark ? Colors.grey[400] : Colors.grey[600],
            labelStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
            unselectedLabelStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
            tabs: const [
              Tab(height: 48, text: 'Filter'),
              Tab(height: 48, text: 'Group By'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _filterTab(bool isDark) {
    final active = _activeFilters();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (active.isNotEmpty) ...[
          const FilterSectionTitle(
            'Active Filters',
            color: MoboTheme.primaryColor,
            top: 16,
          ),
          ActivatedFilterList(
            activeList: active.keys.toList(),
            onRemove: (label) {
              final tech = active[label];
              if (tech == null) return;
              widget.setDialogState(() {
                widget.tempFilters.remove(tech);
                widget.tempSelectedDates?.remove(tech);
              });
            },
          ),
        ],
        for (final (index, section) in widget.filterMap.entries.indexed) ...[
          // The first heading of the tab sits closer to the tabs.
          FilterSectionTitle(
            section.key,
            top: active.isEmpty && index == 0 ? 16 : 24,
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in section.value.entries)
                section.key == 'Date'
                    ? FilterOptionChip(
                        label: _dateLabel(option.key, option.value),
                        icon: HugeIcons.strokeRoundedCalendar03,
                        selected: widget.tempFilters.contains(option.value),
                        onTap: () =>
                            _pickDate(option.value, section.value, isDark),
                      )
                    : FilterOptionChip(
                        label: option.key,
                        selected: widget.tempFilters.contains(option.value),
                        onTap: () => _toggle(option.value),
                      ),
            ],
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }

  /// Spaced as mobo Event's Group By tab: 20 above the heading and below it,
  /// 16 above and below each option, and 10 either side of the rule under
  /// None.
  Widget _groupByTab(bool isDark) {
    if (widget.groupMap.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            'No groups found for ${widget.title}',
            style: TextStyle(
              fontSize: 14,
              color: MoboTheme.secondaryLabelColor(isDark),
            ),
          ),
        ),
      );
    }

    final divider = isDark ? Colors.grey[700] : Colors.grey[300];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Text(
          'Group ${widget.title} by',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.grey[200] : Colors.grey[800],
          ),
        ),
        const SizedBox(height: 8),
        for (final entry in widget.groupMap.entries)
          ..._groupOption(entry.key, entry.value, divider),
        const SizedBox(height: 20),
      ],
    );
  }

  List<Widget> _groupOption(
    String label,
    Map<String, dynamic> data,
    Color? divider,
  ) {
    final tech = data['value'] as String?;
    final description = data['description'] as String?;
    final hasUnits = data['hasUnits'] == true;
    final selected = widget.tempGroupBy == tech;

    return [
      GroupByOptionRow(
        title: label,
        description: description,
        selected: selected,
        onTap: () => widget.setDialogState(() {
          widget.onGroupByChanged(tech);
          widget.onDateUnitChanged(
            hasUnits ? (widget.tempDateUnit ?? 'day') : null,
          );
        }),
      ),
      // A rule under None alone: it is the absence of grouping, not one of the
      // fields to group on.
      if (tech == null) ...[
        const SizedBox(height: 10),
        Divider(height: 1, thickness: 1, color: divider),
        const SizedBox(height: 10),
      ],
      if (hasUnits && selected && widget.dateUnits != null)
        for (final unit in widget.dateUnits!.entries)
          GroupByOptionRow(
            title: unit.key,
            compact: true,
            selected: widget.tempDateUnit == unit.value,
            onTap: () => widget.setDialogState(
              () => widget.onDateUnitChanged(unit.value),
            ),
          ),
    ];
  }

  Widget _footer(bool isDark) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(
          height: 1,
          thickness: 1,
          color: isDark ? Colors.grey[800] : Colors.grey.shade200,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: MoboButtonRow(
            secondaryLabel: 'Clear All',
            onSecondary: widget.onClear,
            primaryLabel: 'Apply',
            onPrimary: widget.onSubmit,
          ),
        ),
      ],
    );
  }
}
