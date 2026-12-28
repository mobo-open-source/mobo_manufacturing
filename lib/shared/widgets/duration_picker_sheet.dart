import 'package:flutter/material.dart';

import 'mobo/mobo_theme.dart';

import '../../core/colors/app_colors.dart';

/// Opens the shared "Select Duration" bottom sheet and returns the chosen
/// duration as an "HH:MM" string — the same format already used by every
/// duration text field in this app (Expected/Real Duration, etc.) — or
/// `null` if the sheet was dismissed/cancelled.
///
/// [initial] seeds the sheet with a starting value, in "HH:MM" (or "H:MM")
/// form; anything that doesn't parse falls back to 00:00.
Future<String?> showDurationPickerSheet(
  BuildContext context, {
  String initial = '00:00',
}) {
  final parts = initial.split(':');
  final initialHours = int.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 0;
  final initialMinutes = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _DurationPickerSheet(
      initialHours: initialHours,
      initialMinutes: initialMinutes,
    ),
  );
}

class _DurationPickerSheet extends StatefulWidget {
  final int initialHours;
  final int initialMinutes;

  const _DurationPickerSheet({
    required this.initialHours,
    required this.initialMinutes,
  });

  @override
  State<_DurationPickerSheet> createState() => _DurationPickerSheetState();
}

class _DurationPickerSheetState extends State<_DurationPickerSheet>
    with SingleTickerProviderStateMixin {
  static const int _maxHours = 50;

  // Same real `TabController` + `TabBar` pattern as the Filter & Group By
  // sheet (`FilterGroupWidget`), not a hand-rolled two-button row, so the
  // segmented control reads identically everywhere it appears in the app.
  late final TabController _tabController;
  late int _hours = widget.initialHours.clamp(0, _maxHours);
  late int _minutes = widget.initialMinutes.clamp(0, 59);

  late final FixedExtentScrollController _hoursController =
      FixedExtentScrollController(initialItem: _hours);
  late final FixedExtentScrollController _minutesController =
      FixedExtentScrollController(initialItem: _minutes);

  late final TextEditingController _hoursTextController = TextEditingController(
    text: _hours.toString().padLeft(2, '0'),
  );
  late final TextEditingController _minutesTextController =
      TextEditingController(text: _minutes.toString().padLeft(2, '0'));

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _hoursController.dispose();
    _minutesController.dispose();
    _hoursTextController.dispose();
    _minutesTextController.dispose();
    super.dispose();
  }

  void _submit() {
    int hours = _hours;
    int minutes = _minutes;
    if (_tabController.index == 1) {
      hours = int.tryParse(_hoursTextController.text) ?? 0;
      minutes = int.tryParse(_minutesTextController.text) ?? 0;
    }
    hours = hours.clamp(0, _maxHours);
    minutes = minutes.clamp(0, 59);
    final result =
        '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final accent = AppColors.primary;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? Colors.grey[900] : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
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
                        'Select Duration',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.close,
                            size: 20,
                            color: isDark ? Colors.white54 : Colors.black54,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  decoration: BoxDecoration(
                    color: isDark ? Colors.grey[800] : Colors.grey[100],
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    indicator: BoxDecoration(
                      color: isDark ? const Color(0xFF2A2A2A) : accent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    indicatorPadding: const EdgeInsets.all(4),
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    labelColor: Colors.white,
                    unselectedLabelColor: isDark
                        ? Colors.grey[400]
                        : Colors.grey[600],
                    labelStyle: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                    unselectedLabelStyle: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                    tabs: const [
                      Tab(
                        height: 48,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.sync, size: 16),
                            SizedBox(width: 6),
                            Text('Wheel'),
                          ],
                        ),
                      ),
                      Tab(
                        height: 48,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.edit, size: 16),
                            SizedBox(width: 6),
                            Text('Custom'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                if (_tabController.index == 0)
                  _buildWheelSection(isDark)
                else
                  _buildCustomSection(isDark, accent),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: accent,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: BorderSide(color: accent),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'OK',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWheelSection(bool isDark) {
    const wheelHeight = 160.0;
    const itemExtent = 44.0;

    return SizedBox(
      height: wheelHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // One shared highlight band behind both wheels, instead of each
          // wheel drawing its own, so the selection reads as a single row.
          IgnorePointer(
            child: Container(
              height: itemExtent,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.grey[100],
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: _wheelColumn(
                  controller: _hoursController,
                  itemCount: _maxHours + 1,
                  itemExtent: itemExtent,
                  isDark: isDark,
                  onChanged: (value) => _hours = value,
                ),
              ),
              Text(
                ':',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
              Expanded(
                child: _wheelColumn(
                  controller: _minutesController,
                  itemCount: 60,
                  itemExtent: itemExtent,
                  isDark: isDark,
                  onChanged: (value) => _minutes = value,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _wheelColumn({
    required FixedExtentScrollController controller,
    required int itemCount,
    required double itemExtent,
    required bool isDark,
    required ValueChanged<int> onChanged,
  }) {
    return ListWheelScrollView.useDelegate(
      controller: controller,
      itemExtent: itemExtent,
      perspective: 0.003,
      diameterRatio: 1.6,
      physics: const FixedExtentScrollPhysics(),
      onSelectedItemChanged: (index) => setState(() => onChanged(index)),
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: itemCount,
        builder: (context, index) {
          final selected = controller.hasClients
              ? controller.selectedItem == index
              : index == controller.initialItem;
          return Center(
            child: Text(
              index.toString().padLeft(2, '0'),
              style: TextStyle(
                fontSize: selected ? 24 : 18,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                color: selected
                    ? (isDark ? Colors.white : Colors.black)
                    : (isDark ? Colors.white38 : Colors.black38),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCustomSection(bool isDark, Color accent) {
    return Row(
      children: [
        Expanded(
          child: _customField(
            label: 'Hours',
            controller: _hoursTextController,
            isDark: isDark,
            accent: accent,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _customField(
            label: 'Minutes',
            controller: _minutesTextController,
            isDark: isDark,
            accent: accent,
          ),
        ),
      ],
    );
  }

  Widget _customField({
    required String label,
    required TextEditingController controller,
    required bool isDark,
    required Color accent,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white60 : Colors.black54,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : Colors.black,
          ),
          decoration: InputDecoration(
            filled: true,
            fillColor: MoboTheme.inputFill(isDark),
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: accent, width: 2),
            ),
          ),
        ),
      ],
    );
  }
}
