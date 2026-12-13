import 'dart:ui' show Locale;

import 'organization_activity_strings.dart';

/// The optional "关联日期" a main fleet announcement can carry (D520): one day
/// or a run of up to 31 days, with a short note. The Host saves it on the HK
/// resource server once SCM has accepted the announcement.
final class AnnouncementRelatedDays {
  AnnouncementRelatedDays({
    required DateTime startsOn,
    DateTime? endsOn,
    String? label,
  }) : startsOn = DateTime(startsOn.year, startsOn.month, startsOn.day),
       endsOn = endsOn == null
           ? null
           : DateTime(endsOn.year, endsOn.month, endsOn.day),
       label = (label?.trim().isEmpty ?? true) ? null : label!.trim() {
    final end = this.endsOn;
    if (end != null &&
        (end.isBefore(this.startsOn) ||
            end.difference(this.startsOn).inDays > 30)) {
      throw const FormatException('Related days span 1–31 days');
    }
    if ((this.label?.length ?? 0) > labelLimit ||
        (this.label?.runes.any((c) => c < 0x20 || c == 0x7f) ?? false)) {
      throw const FormatException('Related days label');
    }
  }

  static const labelLimit = 40;

  final DateTime startsOn;
  final DateTime? endsOn;
  final String? label;

  static String _day(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  Map<String, Object?> toWire() => {
    'startsOn': _day(startsOn),
    'endsOn': endsOn == null ? null : _day(endsOn!),
    'label': label,
  };

  static DateTime? _parseDay(Object? value) {
    if (value is! String) return null;
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
    if (match == null) return null;
    final date = DateTime(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
    );
    return _day(date) == value ? date : null;
  }

  /// The wire form; throws [FormatException] for anything unreadable.
  factory AnnouncementRelatedDays.parse(Object? row) {
    if (row is! Map) throw const FormatException('Related days');
    final keys = row.keys.toSet();
    if (!{'startsOn', 'endsOn', 'label'}.containsAll(keys) ||
        !keys.contains('startsOn')) {
      throw const FormatException('Related days fields');
    }
    final starts = _parseDay(row['startsOn']);
    final ends = row['endsOn'] == null ? null : _parseDay(row['endsOn']);
    final label = row['label'];
    if (starts == null ||
        (row['endsOn'] != null && ends == null) ||
        (label != null && label is! String)) {
      throw const FormatException('Related days values');
    }
    return AnnouncementRelatedDays(
      startsOn: starts,
      endsOn: ends,
      label: label as String?,
    );
  }

  /// "12月20日" or "12月20日–12月22日", for the form and its summary.
  String get summary => localizedSummary();

  String localizedSummary([Locale? locale]) {
    final start = activityMonthDay(startsOn, locale);
    final end = endsOn;
    return end == null || end == startsOn
        ? start
        : activityString(locale, 'activity.date.range', {
            'start': start,
            'end': activityMonthDay(end, locale),
          });
  }
}

/// A management port whose Host can save related days (D520). Ports that do
/// not implement it never show the field.
abstract interface class AnnouncementRelatedDaysSupport {
  bool get relatedDaysAvailable;
}
