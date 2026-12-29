import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/services/mo_dates.dart';

/// The end date of a manufacturing order has to be later than its scheduled
/// date, so each date picker only offers the days that keep it so.
void main() {
  final start = DateTime(2026, 11, 26, 14, 30);
  final end = DateTime(2026, 11, 25);

  test('the end is offered from the day after the scheduled date', () {
    expect(earliestEndDate(start), DateTime(2026, 11, 27));
    expect(earliestEndDate(DateTime(2026, 12, 31)), DateTime(2027, 1, 1));
  });

  test('the scheduled date is offered up to the day before the end', () {
    expect(
      latestScheduledDate(DateTime(2026, 12, 1, 9)),
      DateTime(2026, 11, 30),
    );
    expect(latestScheduledDate(DateTime(2027, 1, 1)), DateTime(2026, 12, 31));
  });

  test('no date to compare with leaves the picker unbounded', () {
    expect(earliestEndDate(null), isNull);
    expect(latestScheduledDate(null), isNull);
  });

  test(
    'an end on or before the start is refused, whatever the time of day',
    () {
      expect(endsAfterStart(start, end), isFalse);
      expect(
        endsAfterStart(DateTime(2026, 11, 26, 8), DateTime(2026, 11, 26, 20)),
        isFalse,
      );
      expect(endsAfterStart(start, DateTime(2026, 11, 27)), isTrue);
    },
  );

  test('a missing date cannot be wrong', () {
    expect(endsAfterStart(null, end), isTrue);
    expect(endsAfterStart(start, null), isTrue);
  });

  test('the two bounds agree: the earliest end is later than its start', () {
    expect(endsAfterStart(start, earliestEndDate(start)), isTrue);
    expect(endsAfterStart(latestScheduledDate(end), end), isTrue);
  });
}
