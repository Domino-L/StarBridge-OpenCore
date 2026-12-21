import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../app/localization/app_strings.dart';
import '../../../achievements/achievement_catalog.dart';
import '../../../achievements/achievement_presentation.dart';
import '../journal_models.dart';

/// Title and picture of an earned achievement, when the client knows it.
typedef JournalAchievement = ({String name, String? asset});
typedef JournalAchievementLookup = JournalAchievement? Function(String id);

/// Lifetime hours and their source, independent of local journal coverage.
typedef JournalPlaytime = ValueListenable<({int hours, bool account})?>;

/// Words for one built page. Display names come from the month's catalogs.
final class JournalCopy {
  JournalCopy(BuildContext context, {this.lookup})
    : strings = AppStrings.of(context);

  final AppStrings strings;
  final JournalAchievementLookup? lookup;

  bool get _english => strings.locale.languageCode == 'en';

  String t(String key, [Map<String, Object> values = const {}]) {
    var text = strings.text('journal.$key');
    for (final entry in values.entries) {
      text = text.replaceAll('{${entry.key}}', '${entry.value}');
    }
    return text;
  }

  String number(int value) => value.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (match) => '${match[1]},',
  );

  String duration(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = seconds ~/ 60 % 60;
    if (hours == 0) return t('duration.minutes', {'minutes': minutes});
    return t(minutes == 0 ? 'duration.wholeHours' : 'duration.hours', {
      'hours': number(hours),
      'minutes': minutes,
    });
  }

  String about(int seconds) => t('about', {'value': duration(seconds)});

  String playtime({required int hours, required bool account}) =>
      t(account ? 'playtime.account' : 'playtime.thisPc', {
        'duration': t('summary.hours', {'hours': number(hours)}),
      });

  String monthName(int month) => t('months').split('|')[month - 1];

  String yearMonth(DateTime month) => t('yearMonth', {
    'year': month.year,
    'month': _english ? monthName(month.month) : month.month,
  });

  String date(DateTime date) => t('date', {
    'month': _english ? monthName(date.month) : date.month,
    'day': date.day,
  });

  /// Today and yesterday by name, other days by weekday.
  String weekday(DateTime date, DateTime today) {
    if (date == today) return t('today');
    if (date == DateTime(today.year, today.month, today.day - 1)) {
      return t('yesterday');
    }
    return t('weekdays').split('|')[date.weekday - 1];
  }

  String ship(Map<String, JournalShipDisplay> catalog, String id) {
    final ship = catalog[id];
    if (ship == null) return id;
    return _english ? ship.englishName : ship.name;
  }

  String place(Map<String, JournalPlaceDisplay> catalog, String id) {
    final place = catalog[id];
    if (place == null) return id;
    return _english ? place.englishName : place.name;
  }

  JournalAchievement? achievement(String id) {
    final known = lookup?.call(id);
    if (known != null) return known;
    for (final definition in achievementCatalog) {
      if (definition.id != id || definition.hidden) continue;
      return (
        name: achievementDisplayName(definition, strings),
        asset: definition.earnedAsset,
      );
    }
    return null;
  }

  String moment(JournalStar star, JournalMonth month) {
    final id = star.subjectId ?? '';
    final count = star.value ?? 0;
    return switch (star.kind) {
      JournalKind.firstPlace => t('moment.firstPlace', {
        'name': place(month.placeCatalog, id),
      }),
      JournalKind.firstShip => t('moment.firstShip', {
        'name': ship(month.shipCatalog, id),
      }),
      JournalKind.returnShip => t('moment.returnShip', {
        'name': ship(month.shipCatalog, id),
        'count': count,
      }),
      JournalKind.shipAdded => t(
        count > 1 ? 'moment.shipsAdded' : 'moment.shipAdded',
        {'name': ship(month.shipCatalog, id), 'count': count},
      ),
      JournalKind.achievement => switch (achievement(id)) {
        final found? => t('moment.achievement', {'name': found.name}),
        null => t('moment.newAchievement'),
      },
      JournalKind.streakPlace => t('moment.streakPlace', {
        'name': place(month.placeCatalog, id),
        'count': count,
      }),
      JournalKind.streakOnline => t('moment.streakOnline', {'count': count}),
      JournalKind.longestDay => t('moment.longestDay', {
        'duration': duration(count),
      }),
    };
  }
}
