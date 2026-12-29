/// The earliest day the end of a manufacturing order can be picked on: the day
/// after [start], since the end has to be later than the scheduled date. Null
/// when there is no scheduled date to be later than.
DateTime? earliestEndDate(DateTime? start) =>
    start == null ? null : DateTime(start.year, start.month, start.day + 1);

/// The latest day the scheduled date of a manufacturing order can be picked on:
/// the day before [end], so that the end stays later than it. Null when there
/// is no end date to stay before.
DateTime? latestScheduledDate(DateTime? end) =>
    end == null ? null : DateTime(end.year, end.month, end.day - 1);

/// Whether [end] is a later day than [start]; true while either is missing.
bool endsAfterStart(DateTime? start, DateTime? end) {
  if (start == null || end == null) return true;
  return DateTime(
    end.year,
    end.month,
    end.day,
  ).isAfter(DateTime(start.year, start.month, start.day));
}
