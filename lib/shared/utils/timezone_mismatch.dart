import 'package:timezone/timezone.dart' as tz;

/// `UTC+05:30`, `UTC-08:00`, `UTC` — an offset as people write it.
String formatUtcOffset(Duration offset) {
  if (offset == Duration.zero) return 'UTC';
  final minutes = offset.inMinutes.abs();
  final sign = offset.isNegative ? '-' : '+';
  final hours = (minutes ~/ 60).toString().padLeft(2, '0');
  final rest = (minutes % 60).toString().padLeft(2, '0');
  return 'UTC$sign$hours:$rest';
}

/// How the device's timezone differs from the user's Odoo timezone (`tz` of
/// `res.users`).
///
/// The app turns the UTC times Odoo stores into the **device's** timezone, while
/// Odoo uses the user's own timezone for its reports and emails — so the same
/// moment can read differently in the two. This tells when that is the case.
class TimezoneMismatch {
  /// The device's offset from UTC, as `UTC+05:30`.
  final String deviceOffset;

  /// The Odoo timezone's offset from UTC right now.
  final String userOffset;

  const TimezoneMismatch({
    required this.deviceOffset,
    required this.userOffset,
  });

  /// The mismatch between the device and [userTimezone] (an Odoo timezone name
  /// such as `Europe/Brussels`) at [now], or null when their offsets agree, the
  /// user has no timezone set, or the name is not one the app knows.
  ///
  /// The offsets are compared at [now], not the zones' names: `Europe/London`
  /// and `UTC` are different zones that agree for half of the year.
  static TimezoneMismatch? between(String? userTimezone, {DateTime? now}) {
    final name = userTimezone?.trim() ?? '';
    if (name.isEmpty || name == 'false') return null;

    final moment = (now ?? DateTime.now()).toUtc();
    final Duration userOffset;
    try {
      userOffset = tz.TZDateTime.from(
        moment,
        tz.getLocation(name),
      ).timeZoneOffset;
    } catch (_) {
      // The timezone database is not loaded, or the name is not in it.
      return null;
    }

    final deviceOffset = moment.toLocal().timeZoneOffset;
    if (deviceOffset == userOffset) return null;
    return TimezoneMismatch(
      deviceOffset: formatUtcOffset(deviceOffset),
      userOffset: formatUtcOffset(userOffset),
    );
  }
}
