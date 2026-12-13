import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../platform/bridge/daily_sign_bridge_models.dart';
import 'daily_sign_motion.dart';

int dailySignLanguage(Locale locale) {
  if (locale.languageCode != 'zh') return 2;
  return locale.scriptCode == 'Hant' ||
          const {'TW', 'HK', 'MO'}.contains(locale.countryCode)
      ? 1
      : 0;
}

String dailySignText(
  int language,
  String simplified,
  String traditional,
  String english,
) => [simplified, traditional, english][language];

final class DailySignWordbookStore {
  DailySignWordbookStore({AssetBundle? bundle})
    : _bundle = bundle ?? rootBundle;
  static const baseVersion = 59;
  final AssetBundle _bundle;
  final _versions = <int, Future<DailySignWordbook>>{};
  final _ships = <int, Future<DailySignShips>>{};

  Future<DailySignShips> loadShips(int? version) {
    if (version == null || version <= 0) {
      return Future.value(DailySignShips.empty);
    }
    return _ships.putIfAbsent(version, () async {
      try {
        final source = jsonDecode(
          await _bundle.loadString('assets/daily-sign/ships-v$version.json'),
        );
        return source is Map<String, Object?> && source['version'] == version
            ? DailySignShips.decode(source['ships'])
            : DailySignShips.empty;
      } on FlutterError {
        return DailySignShips.empty;
      } on FormatException {
        return DailySignShips.empty;
      }
    });
  }

  Future<DailySignWordbook> load(int version) =>
      _versions.putIfAbsent(version, () async {
        if (version <= 0) return DailySignWordbook.empty;
        try {
          final path = 'assets/daily-sign/wordbook-v$version.json';
          final source = jsonDecode(await _bundle.loadString(path));
          return source is Map<String, Object?> && source['version'] == version
              ? DailySignWordbook.decode(source)
              : DailySignWordbook.empty;
        } on FlutterError {
          return DailySignWordbook.empty;
        } on FormatException {
          return DailySignWordbook.empty;
        }
      });
}

final class DailySignWordbook {
  const DailySignWordbook(
    this.entries, {
    this.vehicleLines = const [],
    this.actionRoles = const {},
  });
  static const empty = DailySignWordbook({});

  factory DailySignWordbook.decode(Map<String, Object?> json) {
    final entries = json['entries'];
    final vehicle = json['vehicleLines'];
    Map<String, String> roles(Object? data) => {
      if (data is Map<String, Object?>)
        for (final entry in data.entries)
          if (entry.value is String) entry.key: entry.value as String,
    };
    return DailySignWordbook(
      {
        if (entries is Map<String, Object?>)
          for (final entry in entries.entries)
            if (entry.value case final List<Object?> values
                when values.length == 3 &&
                    values.every((value) => value is String))
              entry.key: values.cast<String>(),
      },
      vehicleLines: [
        if (vehicle is List<Object?>)
          for (final row in vehicle)
            if (row is Map<String, Object?> &&
                row['key'] is String &&
                row['rule'] is String)
              (key: row['key'] as String, rule: row['rule'] as String),
      ],

      actionRoles: roles(json['actionRoles']),
    );
  }

  final Map<String, List<String>> entries;
  final List<({String key, String rule})> vehicleLines;
  final Map<String, String> actionRoles;

  String? lookup(String? key, int language) => entries[key]?[language];

  String? phrase(String? key, int language, Map<String, String> values) {
    final source = lookup(key, language);
    if (source == null) return null;
    final pattern = RegExp(r'\{([^{}]+)\}');
    if (pattern.allMatches(source).any((m) => !values.containsKey(m[1]))) {
      return null;
    }
    return source.replaceAllMapped(pattern, (m) => values[m[1]]!);
  }
}

final class DailySignShips {
  const DailySignShips(this.names, this.roles);
  static const empty = DailySignShips({}, {});

  final Map<String, List<String>> names;
  final Map<String, String> roles;

  factory DailySignShips.decode(Object? source) {
    final names = <String, List<String>>{};
    final roles = <String, String>{};
    if (source is List<Object?>) {
      for (final row in source) {
        if (row case [String key, List<Object?> values, final Object? role]
            when values.length == 3 &&
                values.every((value) => value is String)) {
          names[key] = values.cast<String>();
          if (role is String) roles[key] = role;
        }
      }
    }
    return DailySignShips(names, roles);
  }
}

final class DailySignPresentation {
  const DailySignPresentation(
    this.sign,
    this.words,
    this.baseWords,
    this.language, {
    this.ships = DailySignShips.empty,
  });

  final DailySign sign;
  final DailySignWordbook words, baseWords;
  final DailySignShips ships;
  final int language;

  String _copy(String cn, String tw, String en) =>
      dailySignText(language, cn, tw, en);
  String get neutral => _copy('暂无内容', '暫無內容', 'Unavailable');
  String rarityName(String? key) =>
      words.lookup(key, language) ??
      baseWords.lookup(key, language) ??
      _copy('今日签', '今日籤', 'Daily sign');
  String get rarity => rarityName(sign.rarity);
  String get fortune =>
      words.lookup(sign.fortune, language) ??
      baseWords.lookup(sign.fortune, language) ??
      neutral;
  String? get nickname {
    final names = sign.nicknameKeys
        .map((key) => words.lookup(key, language))
        .nonNulls;
    return names.isEmpty ? null : names.join(language == 2 ? ' ' : '');
  }

  String action(DailySignAction value) =>
      words.lookup(value.key, language) ?? neutral;
  List<String> get items => sign.items
      .map(
        (key) =>
            words.lookup(key, language) ?? _copy('幸运物品', '幸運物品', 'Lucky item'),
      )
      .toList();

  String? get vehicleName {
    if (sign.blank) return _copy('随便', '隨便', 'Anything');
    if (sign.fortune == 'super-unlucky') return _copy('步行', '步行', 'On foot');
    if (sign.vehicleState != 'SELECTED') return null;
    return ships.names[sign.shipKey]?[language];
  }

  String? get hour {
    if (sign.blank) return null;
    if (sign.hourEvent case final event?) {
      return words.lookup(event, language) ?? neutral;
    }
    if (sign.hourRange case final slot?) {
      return '${_minute(slot.start)} – ${_minute(slot.end)}';
    }
    return null;
  }

  String _minute(int value) =>
      '${(value ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';

  Map<String, String> get _parameters {
    final first = sign.good.firstOrNull;
    final gameplay = words.lookup(first?.key, language);
    return {
      '座驾': ?vehicleName,
      if (!sign.blank && sign.hourEvent == null && sign.hourRange != null)
        '准点': _minute(sign.hourRange!.start),
      if (sign.daysOwned case final days?) '天数': '$days',
      if (gameplay != null && gameplay.isNotEmpty)
        '玩法': language == 2
            ? '${gameplay[0].toLowerCase()}${gameplay.substring(1)}'
            : gameplay,
    };
  }

  String? get description {
    if (sign.blank) return null;
    final text = words.phrase(sign.description, language, _parameters);
    if (text != null) return text;
    // D615: a line about today's ride is left out when there is no ride.
    final source = words.lookup(sign.description, language);
    return vehicleName == null && (source?.contains('{座驾}') ?? false)
        ? null
        : neutral;
  }

  String? get vehicleLine {
    if (sign.blank) {
      return _copy('看哪艘顺眼开哪艘', '看哪艘順眼開哪艘', 'Fly whichever looks good');
    }
    if (sign.fortune == 'super-unlucky') {
      return _copy('今天别开船', '今天別開船', 'No flying today');
    }
    if (sign.vehicleState != 'SELECTED' || vehicleName == null) return null;
    final role = ships.roles[sign.shipKey];
    final firstRole = words.actionRoles[sign.good.firstOrNull?.key];
    final candidates = <String>[];
    String? fallback;
    for (final row in words.vehicleLines) {
      final text = words.phrase(row.key, language, _parameters);
      if (text == null) continue;
      switch (row.rule) {
        case 'fallback':
          fallback = text;
        case 'firstGameplay'
            when sign.owned != false && role != null && role == firstRole:
          candidates.add(text);
      }
    }
    if (candidates.isEmpty) return fallback;
    return candidates[dailySignSeed(sign.id) % candidates.length];
  }
}

/// Lucky items on one line of text that breaks between two items, not inside
/// a name (D615): a word joiner holds a name together and the separator stays
/// with the item before it. A single item has nothing to be broken from, and a
/// long name keeps its own word breaks.
String dailySignItemLine(List<String> items) =>
    items.length < 2 ? items.join() : items.map(_heldTogether).join(' · ');

String _heldTogether(String item) => item.runes.length > 18
    ? item
    : item.replaceAll(' ', ' ').runes.map(String.fromCharCode).join('⁠');
