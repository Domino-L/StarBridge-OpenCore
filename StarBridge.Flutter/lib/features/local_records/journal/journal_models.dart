import '../../../shared/ships/ship_catalog_display.dart';
import '../local_records_port.dart';

/// Only ok and empty carry data. Empty months still include calendar coverage.
final class JournalResult<T> {
  const JournalResult._(this.state, this.data);
  const JournalResult.unavailable()
    : this._(LocalRecordsState.unavailable, null);

  final LocalRecordsState state;
  final T? data;

  /// An opt-out or pending choice applies to both journal endpoints.
  JournalResult<Never>? get restriction => switch (state) {
    LocalRecordsState.off || LocalRecordsState.confirmationRequired =>
      JournalResult<Never>._(state, null),
    _ => null,
  };

  static JournalResult<T> _parse<T>(
    LocalRecordsData wire,
    T Function(bool empty) read,
  ) {
    final state = LocalRecordsState.values
        .where((s) => s.name == wire['state'])
        .firstOrNull;
    if (state == null) return JournalResult<T>.unavailable();
    if (state != LocalRecordsState.ok && state != LocalRecordsState.empty) {
      return JournalResult<T>._(state, null);
    }
    try {
      return JournalResult<T>._(state, read(state == LocalRecordsState.empty));
    } on FormatException {
      return JournalResult<T>.unavailable();
    }
  }
}

String journalMonthKey(DateTime month) =>
    '${month.year.toString().padLeft(4, '0')}-'
    '${month.month.toString().padLeft(2, '0')}';

final class JournalMonth {
  JournalMonth._(LocalRecordsData wire, bool empty)
    : month = _month(wire['month']),
      backfillWaitingForGame = wire['backfill'] == 'waitingForGame',
      today = _date(wire['today']),
      firstRecordedDate = wire.optionalDate('firstRecordedDate'),
      shipHoursSince = wire.optionalDate('shipHoursSince'),
      totals = JournalTotals._(_object(wire['totals'])),
      ships = wire.rows('ships', JournalShip._),
      places = wire.rows('places', JournalPlace._),
      shipCatalog = wire.catalog('shipCatalog', JournalShipDisplay._),
      placeCatalog = wire.catalog('placeCatalog', JournalPlaceDisplay._),
      moments = List.unmodifiable(
        wire.rows('moments', JournalMoment._read).nonNulls,
      ) {
    final dates = {for (final moment in moments) moment.id: moment.date};
    days = wire.rows('days', (row) => JournalDay._(row, dates));
    final recorded = days.map((day) => day.date).toSet();
    if (days.isEmpty != empty ||
        recorded.length != days.length ||
        recorded.any((date) => !_inMonth(date, month) || date.isAfter(today)) ||
        dates.length != moments.length ||
        !recorded.containsAll(dates.values) ||
        (empty && (ships.isNotEmpty || places.isNotEmpty))) {
      _invalid();
    }
    final longest = totals.longestDay;
    if (longest != null && !recorded.contains(longest.date)) _invalid();
    if (ships.any((s) => !shipCatalog.containsKey(s.modelId)) ||
        places.any((p) => !placeCatalog.containsKey(p.placeId))) {
      _invalid();
    }
    for (final day in days) {
      if (!day.shipIds.every(shipCatalog.containsKey) ||
          !day.placeIds.every(placeCatalog.containsKey)) {
        _invalid();
      }
      if (day.star case final star?) _checkSubject(star);
    }
    for (final moment in moments) {
      _checkSubject(moment);
    }
  }

  void _checkSubject(JournalStar star) {
    final valid = switch (star.kind) {
      JournalKind.firstShip ||
      JournalKind.returnShip ||
      JournalKind.shipAdded => shipCatalog.containsKey(star.subjectId),
      JournalKind.firstPlace ||
      JournalKind.streakPlace => placeCatalog.containsKey(star.subjectId),
      JournalKind.achievement ||
      JournalKind.streakOnline ||
      JournalKind.longestDay => true,
    };
    if (!valid) _invalid();
  }

  static JournalResult<JournalMonth> parse(LocalRecordsData wire) =>
      JournalResult._parse(wire, (empty) => JournalMonth._(wire, empty));

  final DateTime month;
  final bool backfillWaitingForGame;
  final DateTime today;
  final DateTime? firstRecordedDate;
  final DateTime? shipHoursSince;
  final JournalTotals totals;
  late final List<JournalDay> days;
  final List<JournalShip> ships;
  final List<JournalPlace> places;
  final Map<String, JournalShipDisplay> shipCatalog;
  final Map<String, JournalPlaceDisplay> placeCatalog;
  final List<JournalMoment> moments;
}

final class JournalShipDisplay {
  JournalShipDisplay._(LocalRecordsData row)
    : name = _text(row['name']),
      englishName = _text(row['englishName']),
      image = row._optional('image', _asset),
      thumbnail = row._optional('thumbnail', _asset);

  static String _asset(Object? value) =>
      ShipCatalogDisplay.image(_text(value)) ?? _invalid();

  final String name;
  final String englishName;
  final String? image;
  final String? thumbnail;
}

final class JournalPlaceDisplay {
  JournalPlaceDisplay._(LocalRecordsData row)
    : name = _text(row['name']),
      englishName = _text(row['englishName']),
      art = row.optionalText('art') {
    if (art != null && !_artKeys.contains(art)) _invalid();
  }

  static const _artKeys = {
    'area18',
    'grimhex',
    'levski',
    'lorville',
    'new-babbage',
    'orison',
  };

  final String name;
  final String englishName;
  final String? art;
}

final class JournalTotals {
  JournalTotals._(LocalRecordsData row)
    : playSeconds = row.metric('playSeconds'),
      activeDays = row.metric('activeDays'),
      elapsedDays = _count(row['elapsedDays']),
      longestDay = row.optionalObject('longestDay', JournalLongestDay._),
      missions = row.metric('missions'),
      achievements = row.metric('achievements'),
      quantumJumps = row.metric('quantumJumps'),
      downs = row.metric('downs'),
      shipsDestroyed = row.metric('shipsDestroyed') {
    if (elapsedDays > 31 || (activeDays != null && activeDays! > elapsedDays)) {
      _invalid();
    }
  }

  final int? playSeconds;
  final int? activeDays;
  final int elapsedDays;
  final JournalLongestDay? longestDay;
  final int? missions;
  final int? achievements;
  final int? quantumJumps;
  final int? downs;
  final int? shipsDestroyed;
}

final class JournalLongestDay {
  JournalLongestDay._(LocalRecordsData row)
    : date = _date(row['date']),
      seconds = _count(row['seconds']);

  final DateTime date;
  final int seconds;
}

final class JournalDay {
  JournalDay._(LocalRecordsData row, Map<String, DateTime> momentDates)
    : date = _date(row['date']),
      playSeconds = row.metric('playSeconds'),
      shipIds = row.ids('shipIds'),
      placeIds = row.ids('placeIds'),
      missions = row.metric('missions'),
      achievements = row.metric('achievements'),
      downs = row.metric('downs'),
      shipsDestroyed = row.metric('shipsDestroyed'),
      star = row.optionalObject('star', JournalStar._read) {
    // A newer Host may reference moments whose kind this client skipped.
    momentIds = List.unmodifiable(
      row.ids('momentIds').where((id) => momentDates[id] == date),
    );
  }

  final DateTime date;
  final int? playSeconds;
  final List<String> shipIds;
  final List<String> placeIds;
  final int? missions;
  final int? achievements;
  final int? downs;
  final int? shipsDestroyed;
  final JournalStar? star;
  late final List<String> momentIds;
}

final class JournalShip {
  JournalShip._(LocalRecordsData row)
    : modelId = _text(row['modelId']),
      activeDays = _count(row['activeDays']),
      secondsEstimate = row.metric('secondsEstimate'),
      boardings = row.metric('boardings'),
      destroyed = row.metric('destroyed'),
      firstKnownDrive = _date(row['firstKnownDrive']),
      partial = switch (row['partial']) {
        final bool value => value,
        _ => _invalid(),
      };

  final String modelId;
  final int activeDays;
  final int? secondsEstimate;
  final int? boardings;
  final int? destroyed;
  final DateTime firstKnownDrive;
  final bool partial;
}

final class JournalPlace {
  JournalPlace._(LocalRecordsData row)
    : placeId = _text(row['placeId']),
      visits = _count(row['visits']),
      firstKnownVisit = _date(row['firstKnownVisit']);

  final String placeId;
  final int visits;
  final DateTime firstKnownVisit;
}

enum JournalKind {
  firstPlace,
  firstShip,
  returnShip,
  shipAdded,
  achievement,
  streakPlace,
  streakOnline,
  longestDay;

  static JournalKind? _read(LocalRecordsData row) {
    final name = _text(row['kind']);
    return values.where((kind) => kind.name == name).firstOrNull;
  }
}

final class JournalStar {
  JournalStar._(LocalRecordsData row, this.kind)
    : subjectId = row.optionalText('subjectId'),
      value = row.metric('value');

  static JournalStar? _read(LocalRecordsData row) {
    final kind = JournalKind._read(row);
    return kind == null ? null : JournalStar._(row, kind);
  }

  final JournalKind kind;
  final String? subjectId;
  final int? value;
}

final class JournalMoment extends JournalStar {
  JournalMoment._(super.row, super.kind)
    : id = _text(row['id']),
      date = _date(row['date']),
      super._();

  // returnShip is a daily star only. Inspect kind before any other fields.
  static JournalMoment? _read(LocalRecordsData row) {
    final kind = JournalKind._read(row);
    if (kind == null || kind == JournalKind.returnShip) return null;
    return JournalMoment._(row, kind);
  }

  final String id;
  final DateTime date;
}

final class JournalHistory {
  JournalHistory._(LocalRecordsData wire, bool empty)
    : months = wire.rows('months', JournalHistoryMonth._),
      shipCatalog = wire.catalog('shipCatalog', JournalShipDisplay._) {
    if (months.isEmpty != empty) _invalid();
    for (final month in months) {
      if (month.topModelId != null &&
          !shipCatalog.containsKey(month.topModelId)) {
        _invalid();
      }
    }
  }

  static JournalResult<JournalHistory> parse(LocalRecordsData wire) =>
      JournalResult._parse(wire, (empty) => JournalHistory._(wire, empty));

  final List<JournalHistoryMonth> months;
  final Map<String, JournalShipDisplay> shipCatalog;
}

final class JournalHistoryMonth {
  JournalHistoryMonth._(LocalRecordsData row)
    : month = _month(row['month']),
      playSeconds = row.metric('playSeconds'),
      activeDays = _count(row['activeDays']),
      topModelId = row.optionalText('topModelId'),
      momentCount = _count(row['momentCount']) {
    if (activeDays < 1 || activeDays > 31) _invalid();
  }

  final DateTime month;
  final int? playSeconds;
  final int activeDays;
  final String? topModelId;
  final int momentCount;
}

Never _invalid() => throw const FormatException('Invalid journal payload');

LocalRecordsData _object(Object? value) =>
    value is LocalRecordsData ? value : _invalid();

String _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : _invalid();

int _count(Object? value) => value is int && value >= 0 ? value : _invalid();

bool _inMonth(DateTime date, DateTime month) =>
    date.year == month.year && date.month == month.month;

DateTime _month(Object? value) => _date('${_text(value)}-01');

// Host DateOnly is a calendar date. Reject DateTime's overflow normalization.
DateTime _date(Object? value) {
  final text = _text(value);
  if (text.length != 10) _invalid();
  final date = DateTime.tryParse(text);
  if (date == null || date.year < 1) _invalid();
  final day = date.day.toString().padLeft(2, '0');
  if ('${journalMonthKey(date)}-$day' != text) _invalid();
  return date;
}

extension on LocalRecordsData {
  // The Host emits explicit nulls. A missing key is a broken response.
  T? _optional<T>(String key, T Function(Object?) read) {
    if (!containsKey(key)) _invalid();
    final value = this[key];
    return value == null ? null : read(value);
  }

  int? metric(String key) => _optional(key, _count);
  String? optionalText(String key) => _optional(key, _text);
  DateTime? optionalDate(String key) => _optional(key, _date);
  T? optionalObject<T>(String key, T? Function(LocalRecordsData) read) =>
      _optional<T?>(key, (value) => read(_object(value)));

  List<Object?> _list(String key) {
    final values = this[key];
    return values is List<Object?> ? values : _invalid();
  }

  List<String> ids(String key) => List.unmodifiable(_list(key).map(_text));

  List<T> rows<T>(String key, T Function(LocalRecordsData) read) =>
      List.unmodifiable(_list(key).map((value) => read(_object(value))));

  Map<String, T> catalog<T>(String key, T Function(LocalRecordsData) read) =>
      Map.unmodifiable({
        for (final entry in _object(this[key]).entries)
          _text(entry.key): read(_object(entry.value)),
      });
}
