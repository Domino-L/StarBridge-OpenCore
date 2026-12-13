import 'package:flutter/widgets.dart';

import '../../shared/clock_field.dart';
import 'organization_activity_strings.dart';

/// Converts wire instants to the viewer's wall clock. Tests can pin the clock
/// to a fixed offset without depending on the machine running Flutter.
class OrganizationActivityTime extends InheritedWidget {
  const OrganizationActivityTime({
    required this.offset,
    required super.child,
    super.key,
  });

  final Duration offset;

  static DateTime Function(DateTime) of(BuildContext context) {
    final offset = context
        .dependOnInheritedWidgetOfExactType<OrganizationActivityTime>()
        ?.offset;
    return offset == null
        ? (instant) => instant.toLocal()
        : (instant) => instant.toUtc().add(offset);
  }

  static WidgetBuilder capture(BuildContext context, WidgetBuilder builder) {
    final offset = context
        .getInheritedWidgetOfExactType<OrganizationActivityTime>()
        ?.offset;
    return offset == null
        ? builder
        : (routeContext) => OrganizationActivityTime(
            offset: offset,
            child: Builder(builder: builder),
          );
  }

  @override
  bool updateShouldNotify(OrganizationActivityTime oldWidget) =>
      offset != oldWidget.offset;
}

String activityClock(DateTime wall) => clockText(wall.hour * 60 + wall.minute);

String activityDay(DateTime wall, DateTime now, [Locale? locale]) {
  final day = DateTime.utc(wall.year, wall.month, wall.day);
  final today = DateTime.utc(now.year, now.month, now.day);
  final label = switch (day.difference(today).inDays) {
    0 => activityString(locale, 'activity.date.today'),
    1 => activityString(locale, 'activity.date.tomorrow'),
    -1 => activityString(locale, 'activity.date.yesterday'),
    _ =>
      activityUsesEnglish(locale)
          ? activityMonthDay(wall, locale)
          : '${wall.month.toString().padLeft(2, '0')}-${wall.day.toString().padLeft(2, '0')}',
  };
  return activityString(locale, 'activity.date.withWeekday', {
    'date': label,
    'weekday': activityWeekday(wall.weekday, locale),
  });
}

Duration? activityZoneOffset(String? zone) => switch (zone) {
  'Asia/Shanghai' ||
  'China Standard Time' ||
  'Asia/Hong_Kong' ||
  'Asia/Taipei' ||
  'Taipei Standard Time' ||
  'Asia/Singapore' => const Duration(hours: 8),
  'Asia/Tokyo' ||
  'Tokyo Standard Time' ||
  'Asia/Seoul' ||
  'Korea Standard Time' => const Duration(hours: 9),
  'America/Regina' ||
  'Canada Central Standard Time' => const Duration(hours: -6),
  _ => pollZoneOffset(zone),
};

String pollOffset(Duration offset) {
  final hours = offset.inMinutes.abs() ~/ 60;
  final minutes = offset.inMinutes.abs() % 60;
  return '${offset.isNegative ? '-' : '+'}${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
}

const pollFixedZones = {
  210: 'Asia/Tehran',
  270: 'Asia/Kabul',
  330: 'Asia/Kolkata',
  345: 'Asia/Kathmandu',
  390: 'Asia/Yangon',
  525: 'Australia/Eucla',
  570: 'Australia/Darwin',
  -570: 'Pacific/Marquesas',
};

String pollZoneId(Duration offset) {
  final minutes = offset.inMinutes;
  if (minutes == 0) return 'Etc/UTC';
  if (minutes % 60 == 0) {
    return 'Etc/GMT${minutes > 0 ? '-' : '+'}${minutes.abs() ~/ 60}';
  }
  return pollFixedZones[minutes] ?? 'UTC${pollOffset(offset)}';
}

Duration? pollZoneOffset(String? zone) {
  if (zone == 'UTC' || zone == 'Z' || zone == 'Etc/UTC') return Duration.zero;
  for (final row in pollFixedZones.entries) {
    if (row.value == zone) return Duration(minutes: row.key);
  }
  if (zone != null && zone.startsWith('Etc/GMT')) {
    final hour = int.tryParse(zone.substring('Etc/GMT'.length));
    return Duration(hours: -(hour ?? 0));
  }
  final match = RegExp(r'^(?:UTC)?([+-])(\d{1,2})(?::(\d{2}))?$')
      .firstMatch(zone ?? '');
  if (match == null) return null;
  final minutes = int.parse(match[2]!) * 60 + int.parse(match[3] ?? '0');
  return Duration(minutes: match[1] == '-' ? -minutes : minutes);
}

Duration activityWallOffset(DateTime instant, DateTime wall) => DateTime.utc(
  wall.year,
  wall.month,
  wall.day,
  wall.hour,
  wall.minute,
  wall.second,
  wall.millisecond,
  wall.microsecond,
).difference(instant.toUtc());

DateTime activityFormWall(DateTime instant, Duration? offset) =>
    offset == null ? instant.toLocal() : instant.toUtc().add(offset);

DateTime activityFormInstant(DateTime day, int minutes, Duration? offset) =>
    offset == null
    ? DateTime(
        day.year,
        day.month,
        day.day,
        minutes ~/ 60,
        minutes % 60,
      ).toUtc()
    : DateTime.utc(
        day.year,
        day.month,
        day.day,
        minutes ~/ 60,
        minutes % 60,
      ).subtract(offset);

String activityOffsetLabel(Duration offset, [Locale? locale]) {
  final minutes = offset.inMinutes.abs();
  final fraction = minutes % 60;
  final sign = offset.isNegative ? '-' : '+';
  final suffix = minutes == 0
      ? ''
      : '$sign${minutes ~/ 60}${fraction == 0 ? '' : ':${fraction.toString().padLeft(2, '0')}'}';
  return activityString(locale, 'activity.zone.offset', {'offset': suffix});
}
