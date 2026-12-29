import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';

import '../../../../shared/widgets/mobo/mobo_theme.dart';

/// The month grid of the MO list's Calendar view, as mobo Event's calendar
/// screen: a brand-filled month row (arrow buttons either side of the month's
/// name), a pale brand band with the day names, then the days — bold, the
/// selected one in a brand ring, a green dot under a day with orders.
class MoCalendarCard<T> extends StatelessWidget {
  final DateTime focusedDay;
  final DateTime? selectedDay;

  /// The orders of a day; a day with any gets a dot.
  final List<T> Function(DateTime day) eventLoader;
  final void Function(DateTime selectedDay, DateTime focusedDay) onDaySelected;

  /// The month shown changed, by an arrow or a swipe.
  final ValueChanged<DateTime> onPageChanged;

  const MoCalendarCard({
    super.key,
    required this.focusedDay,
    required this.selectedDay,
    required this.eventLoader,
    required this.onDaySelected,
    required this.onPageChanged,
  });

  static final DateTime _firstDay = DateTime.utc(2020);
  static final DateTime _lastDay = DateTime.utc(2030, 12, 31);

  static const double _rowHeight = 52;

  /// The selected-day ring.
  static const double _ring = 40;

  /// TableCalendar asserts its focused day lies in `[firstDay, lastDay]`.
  DateTime get _clampedFocus {
    if (focusedDay.isBefore(_firstDay)) return _firstDay;
    if (focusedDay.isAfter(_lastDay)) return _lastDay;
    return focusedDay;
  }

  void _shiftMonth(int by) {
    final target = DateTime(focusedDay.year, focusedDay.month + by);
    if (target.isBefore(DateTime(_firstDay.year, _firstDay.month)) ||
        target.isAfter(_lastDay)) {
      return;
    }
    onPageChanged(target);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dayColor = isDark ? Colors.white : Colors.black;

    return Container(
      decoration: BoxDecoration(
        color: MoboTheme.surface(isDark),
        borderRadius: BorderRadius.circular(AppRadius.md),
        // The style guide's card shadow (black 5%, 0/6, blur 16, spread 2).
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D000000),
            offset: Offset(0, 6),
            blurRadius: 16,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Column(
        children: [
          _monthNav(isDark),
          _weekdayStrip(isDark),
          TableCalendar<T>(
            headerVisible: false,
            daysOfWeekVisible: false,
            rowHeight: _rowHeight,
            // Month swipes only, so a vertical drag on the grid still
            // scrolls (and pulls to refresh) the page around it.
            availableGestures: AvailableGestures.horizontalSwipe,
            firstDay: _firstDay,
            lastDay: _lastDay,
            focusedDay: _clampedFocus,
            calendarFormat: CalendarFormat.month,
            startingDayOfWeek: StartingDayOfWeek.sunday,
            selectedDayPredicate: (day) => isSameDay(selectedDay, day),
            eventLoader: eventLoader,
            onDaySelected: onDaySelected,
            onPageChanged: onPageChanged,
            calendarStyle: const CalendarStyle(
              outsideDaysVisible: false,
              isTodayHighlighted: false,
              cellMargin: EdgeInsets.all(6),
              markerDecoration: BoxDecoration(
                color: StatusColors.green,
                shape: BoxShape.circle,
              ),
              markerSize: 6,
            ),
            calendarBuilders: CalendarBuilders<T>(
              defaultBuilder: (context, day, _) => Center(
                child: Text(
                  '${day.day}',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: dayColor,
                  ),
                ),
              ),
              selectedBuilder: (context, day, _) => Center(
                child: Container(
                  height: _ring,
                  width: _ring,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: MoboTheme.primaryColor, width: 2),
                  ),
                  child: Text(
                    '${day.day}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: dayColor,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// Previous / month name / next, all three brand-filled.
  Widget _monthNav(bool isDark) {
    // Material rather than a coloured Container, so the arrow's ripple draws
    // on top of the fill instead of beneath it.
    Widget arrow(IconData icon, String tip, VoidCallback onTap) => Material(
      color: MoboTheme.primaryColor,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tip,
        color: Colors.white,
        icon: Icon(icon),
        onPressed: onTap,
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          arrow(Icons.chevron_left, 'Previous month', () => _shiftMonth(-1)),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 13),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: MoboTheme.primaryColor,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                DateFormat('MMMM yyyy').format(focusedDay),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          arrow(Icons.chevron_right, 'Next month', () => _shiftMonth(1)),
        ],
      ),
    );
  }

  /// The day names on a pale brand band (a faint white wash in dark mode).
  Widget _weekdayStrip(bool isDark) {
    final style = TextStyle(
      color: isDark ? Colors.white : MoboTheme.primaryColor,
      fontSize: 12,
      fontWeight: FontWeight.w500,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 10),
      color: isDark
          ? Colors.white.withValues(alpha: 0.12)
          : MoboTheme.primaryTint,
      child: Row(
        children: [
          for (final day in const [
            'SUN',
            'MON',
            'TUE',
            'WED',
            'THU',
            'FRI',
            'SAT',
          ])
            // One seventh each, so every name sits over its column.
            Expanded(
              child: Text(day, textAlign: TextAlign.center, style: style),
            ),
        ],
      ),
    );
  }
}
