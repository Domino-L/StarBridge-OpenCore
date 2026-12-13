/// One day, or a run of days, an announcement is about (D520). The Host has
/// already checked the announcement still exists at this revision and added
/// its title; older servers and Hosts simply send none.
final class ActivityAnnouncementDay {
  const ActivityAnnouncementDay({
    required this.announcementId,
    required this.startsOn,
    required this.title,
    this.endsOn,
    this.label,
  });

  final String announcementId, title;

  /// Calendar dates (local midnight); [endsOn] is null for a single day.
  final DateTime startsOn;
  final DateTime? endsOn;

  /// The publisher's short note; the title stands in when it is empty.
  final String? label;

  String get text =>
      (label?.trim().isNotEmpty ?? false) ? label!.trim() : title;

  /// Every date the entry covers, at most 31.
  Iterable<DateTime> get days sync* {
    final last = endsOn ?? startsOn;
    for (
      var day = startsOn, count = 0;
      !day.isAfter(last) && count < 31;
      day = DateTime(day.year, day.month, day.day + 1), count++
    ) {
      yield day;
    }
  }
}

DateTime? _date(Object? value) {
  if (value is! String) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime(year, month, day);
  // Rejects 2030-02-30 and the like, which DateTime would roll over.
  return date.month == month && date.day == day ? date : null;
}

/// The organization's `announcementDays`, or none when the field is missing
/// or anything in it is unreadable: a bad entry never breaks the page.
List<ActivityAnnouncementDay> parseAnnouncementDays(Object? raw) {
  if (raw is! List || raw.length > 50) return const [];
  final days = <ActivityAnnouncementDay>[];
  for (final row in raw) {
    if (row is! Map) return const [];
    final id = row['announcementId'], title = row['title'];
    final label = row['label'];
    final starts = _date(row['startsOn']);
    final ends = row['endsOn'] == null ? null : _date(row['endsOn']);
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        (label != null && label is! String) ||
        starts == null ||
        (row['endsOn'] != null && ends == null) ||
        (ends != null && ends.isBefore(starts))) {
      return const [];
    }
    days.add(
      ActivityAnnouncementDay(
        announcementId: id,
        startsOn: starts,
        endsOn: ends,
        title: title.trim(),
        label: label as String?,
      ),
    );
  }
  return List.unmodifiable(days);
}
