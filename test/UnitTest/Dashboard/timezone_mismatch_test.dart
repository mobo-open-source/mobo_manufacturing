import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/utils/timezone_mismatch.dart';
import 'package:timezone/data/latest.dart' as tz;

/// The app shows dates in the device's timezone; the profile says when that
/// is not the user's Odoo timezone, which is why the two can read differently.
void main() {
  setUpAll(tz.initializeTimeZones);

  group('formatUtcOffset', () {
    test('writes an offset the way people read it', () {
      expect(formatUtcOffset(Duration.zero), 'UTC');
      expect(formatUtcOffset(const Duration(hours: 2)), 'UTC+02:00');
      expect(
        formatUtcOffset(const Duration(hours: 5, minutes: 30)),
        'UTC+05:30',
      );
      expect(formatUtcOffset(const Duration(hours: -8)), 'UTC-08:00');
      expect(
        formatUtcOffset(const Duration(hours: -3, minutes: -30)),
        'UTC-03:30',
      );
    });
  });

  group('TimezoneMismatch.between', () {
    // A fixed moment, so the answer does not depend on when the test runs; the
    // device's own offset is whatever this machine has.
    final now = DateTime.utc(2026, 1, 15, 12);
    final device = now.toLocal().timeZoneOffset;

    test('is null when the user has no timezone', () {
      expect(TimezoneMismatch.between(null, now: now), isNull);
      expect(TimezoneMismatch.between('', now: now), isNull);
      expect(TimezoneMismatch.between('false', now: now), isNull);
    });

    test('is null for a name the app does not know', () {
      expect(TimezoneMismatch.between('Mars/Olympus', now: now), isNull);
    });

    test('is null when the device is on the same offset', () {
      // Whatever zone this machine is on, UTC and Kolkata cannot both match it.
      final zone = device == Duration.zero
          ? 'UTC'
          : device == const Duration(hours: 5, minutes: 30)
          ? 'Asia/Kolkata'
          : null;
      if (zone == null) return;
      expect(TimezoneMismatch.between(zone, now: now), isNull);
    });

    test('names both offsets when they differ', () {
      // Whichever of two zones the device is not on.
      final zone = device == Duration.zero ? 'Asia/Kolkata' : 'UTC';
      final mismatch = TimezoneMismatch.between(zone, now: now);

      expect(mismatch, isNotNull);
      expect(mismatch?.deviceOffset, formatUtcOffset(device));
      expect(mismatch?.userOffset, zone == 'UTC' ? 'UTC' : 'UTC+05:30');
    });

    test(
      'compares offsets at the moment asked, not the names of the zones',
      () {
        // London is UTC in winter and UTC+1 in summer.
        final winter = DateTime.utc(2026, 1, 15, 12);
        final summer = DateTime.utc(2026, 7, 15, 12);
        final london = TimezoneMismatch.between('Europe/London', now: summer);
        final inWinter = TimezoneMismatch.between('Europe/London', now: winter);

        if (summer.toLocal().timeZoneOffset == const Duration(hours: 1)) {
          expect(london, isNull);
        } else {
          expect(london?.userOffset, 'UTC+01:00');
        }
        if (winter.toLocal().timeZoneOffset == Duration.zero) {
          expect(inWinter, isNull);
        } else {
          expect(inWinter?.userOffset, 'UTC');
        }
      },
    );
  });
}
