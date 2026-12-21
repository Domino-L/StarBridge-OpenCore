import '../../support/fixed_offset_date_time.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_theme.dart';

// An instant plus an injected zone becomes local civil fields. Calendar APIs
// accept these fields, never a UTC instant disguised as a local date.
DateTime localWallTime(DateTime instant, Duration offset) {
  final w = instant.toUtc().add(offset);
  return DateTime(w.year, w.month, w.day, w.hour, w.minute, w.second);
}

void main() {
  final calendar = BuiltInHolidayCalendar();
  test('countdown follows the holiday itself and skips the entire day', () {
    expect(calendar.countdown(DateTime(2026, 9, 30, 23, 59)), isNull);
    expect(calendar.countdown(DateTime(2026, 10, 1)), (
      id: 'halloween',
      days: 30,
    ));
    expect(calendar.countdown(DateTime(2026, 10, 31)), isNull);
    expect(calendar.countdown(DateTime(2026, 11, 24)), isNull);
    expect(calendar.countdown(DateTime(2026, 11, 25)), (id: 'xmas', days: 30));
    expect(calendar.countdown(DateTime(2026, 12, 24, 23)), (
      id: 'xmas',
      days: 1,
    ));
    expect(calendar.countdown(DateTime(2026, 12, 25)), isNull);
    expect(calendar.countdown(DateTime(2026, 12, 26)), (
      id: 'newyear',
      days: 6,
    ));
    expect(calendar.countdown(DateTime(2027, 1, 1)), isNull);
  });
  test('spring countdown follows startByYear to 正月初一', () {
    expect(calendar.countdown(DateTime(2027, 1, 7)), (id: 'spring', days: 30));
    expect(calendar.countdown(DateTime(2027, 2, 5)), (id: 'spring', days: 1));
    expect(calendar.countdown(DateTime(2027, 2, 6)), isNull);
    expect(calendar.countdown(DateTime(2027, 12, 27)), (
      id: 'newyear',
      days: 5,
    ));
    expect(calendar.countdown(DateTime(2028, 1, 2)), (id: 'spring', days: 24));
    expect(calendar.countdown(DateTime(2028, 1, 26)), isNull);
    final spring = BuiltInHolidayCalendar([
      calendar.themes.firstWhere((theme) => theme.id == 'spring'),
    ]);
    expect(
      spring.nextCountdownChange(DateTime(2027, 12, 1)),
      DateTime(2027, 12, 27),
    );
    expect(spring.countdown(DateTime(2037, 1, 10)), isNull);
    expect(
      spring.nextCountdownChange(DateTime(2037, 1, 10)),
      DateTime(2037, 1, 11),
    );
  });
  for (final hours in [8, -6, -10, 14]) {
    final offset = Duration(hours: hours);
    DateTime local(DateTime wall) {
      final instant = DateTime.utc(
        wall.year,
        wall.month,
        wall.day,
        wall.hour,
        wall.minute,
        wall.second,
      ).subtract(offset);
      return localWallTime(instant, offset);
    }

    for (final theme in calendar.themes) {
      test('${theme.id} four inclusive boundaries at UTC$hours', () {
        final start = theme.start.at(2027);
        final end = DateTime(2027, theme.end.month, theme.end.day + 1);
        final isolated = BuiltInHolidayCalendar([theme]);
        DateTime zoned(DateTime wall) => FixedOffsetDateTime.fromInstant(
          DateTime.utc(
            wall.year,
            wall.month,
            wall.day,
            wall.hour,
            wall.minute,
            wall.second,
          ).subtract(offset),
          offset,
        );
        for (final (wall, expected) in [
          (start.subtract(const Duration(seconds: 1)), false),
          (start, true),
          (end.subtract(const Duration(seconds: 1)), true),
          (end, false),
        ]) {
          expect(
            isolated.activeOn(zoned(wall)) == theme,
            expected,
            reason: '${theme.id} $wall UTC$hours',
          );
        }
        expect(isolated.nextChangeAfter(local(start)), end);
        expect(
          isolated.nextChangeAfter(
            local(start.subtract(const Duration(seconds: 1))),
          ),
          start,
        );
      });
    }
    test('Christmas/New Year handover and nearest alarm at UTC$hours', () {
      for (final (wall, id, next) in [
        (DateTime(2026, 12, 10, 23, 59, 59), null, DateTime(2026, 12, 11)),
        (DateTime(2026, 12, 31, 23, 59, 59), 'xmas', DateTime(2027, 1, 1)),
        (DateTime(2027, 1, 1), 'newyear', DateTime(2027, 1, 4)),
        (DateTime(2027, 1, 3, 23, 59, 59), 'newyear', DateTime(2027, 1, 4)),
        (DateTime(2027, 1, 4), null, DateTime(2027, 2, 5)),
      ]) {
        expect(calendar.activeOn(local(wall))?.id, id);
        expect(calendar.nextChangeAfter(local(wall)), next);
      }
    });
  }
  test('future cross-year themes use the same inclusive local dates', () {
    final theme = HolidayTheme(
      id: 'winter',
      day: const HolidayDate(1, 1),
      start: const HolidayDate(12, 30),
      end: const HolidayDate(1, 5),
      iconVariant: 'default',
      blessingKey: 'winter',
      mark: xmasHolidayTheme.mark,
      dark: xmasHolidayTheme.dark,
      light: xmasHolidayTheme.light,
      printDark: xmasHolidayTheme.printDark,
      printLight: xmasHolidayTheme.printLight,
    );
    final winter = BuiltInHolidayCalendar([theme]);
    expect(winter.activeOn(DateTime(2026, 12, 29)), isNull);
    expect(winter.activeOn(DateTime(2026, 12, 30)), theme);
    expect(
      winter.nextChangeAfter(DateTime(2026, 12, 31)),
      DateTime(2027, 1, 6),
    );
    expect(winter.activeOn(DateTime(2027, 1, 5, 23, 59, 59)), theme);
    expect(winter.activeOn(DateTime(2027, 1, 6)), isNull);
  });
}
