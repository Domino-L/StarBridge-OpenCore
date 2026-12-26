import 'profile_achievement_uniqueness.dart';
import 'personal_profile_models.dart';
import 'personal_profile_showcases.dart';

typedef ProfileSalute = ({int count, int thisWeek, bool salutedToday});
typedef ProfileGroupProgress = ({String groupId, int earned, int total});

ProfileSalute? readProfileSalute(Object? value) => switch (value) {
  {
    'count': final int count,
    'thisWeek': final int week,
    'salutedToday': final bool today,
  }
      when count >= 0 && week >= 0 && week <= count =>
    (count: count, thisWeek: week, salutedToday: today),
  _ => null,
};

List<ProfileGroupProgress> readProfileProgress(Object? raw) {
  if (raw is! List) return const [];
  final seen = <String>{};
  return [
    for (final row in raw)
      if (row
          case {
            'groupId': final String id,
            'earned': final int earned,
            'total': final int total,
          }
          when total > 0 &&
              earned >= 0 &&
              earned <= total &&
              id.isNotEmpty &&
              seen.add(id))
        (groupId: id, earned: earned, total: total),
  ];
}

/// Additional groups keep their numbered wire slots even when reordered or
/// hidden. Deleting a group compacts the numbers, never the display order.
abstract final class ProfileAchievementSlots {
  static const ids = [
    'achievements',
    'achievements-2',
    'achievements-3',
    'achievements-4',
    'achievements-5',
  ];
  static bool isExtra(String id) => ids.indexOf(id) > 0;
  static int count(Iterable<PersonalProfileModuleLayoutItem> items) =>
      items.fold(1, (n, item) {
        final number = ids.indexOf(item.moduleId) + 1;
        return number > n ? number : n;
      });

  static List<List<String>> groups(
    Iterable<PersonalProfileModuleLayoutItem> layout,
  ) {
    final byId = {
      for (final item in layout) item.moduleId: item.achievementIds,
    };
    return [
      for (final id in ids.take(count(layout)).skip(1))
        byId[id] ?? const <String>[],
    ];
  }

  static List<PersonalProfileModuleLayoutItem> uniqueLayout(
    List<PersonalProfileModuleLayoutItem> layout,
    List<String>? main,
  ) {
    final clean = uniqueAchievementGroups<String>([
      main,
      ...groups(layout),
    ], (id) => id);
    return [
      for (final item in layout)
        if (isExtra(item.moduleId))
          item.copyWith(achievementIds: clean[ids.indexOf(item.moduleId)])
        else
          item,
    ];
  }

  static List<PersonalProfileModuleLayoutItem> attach(
    List<PersonalProfileModuleLayoutItem> layout,
    Object? raw, {
    required bool editable,
    List<String>? main,
  }) {
    final groups = raw is List ? raw.take(ids.length - 1).toList() : const [];
    final byId = {for (final item in layout) item.moduleId: item};
    final result = layout.where((item) => !isExtra(item.moduleId)).toList();
    for (final (index, value) in groups.indexed) {
      final id = ids[index + 1];
      final entry = byId[id];
      if (!editable && entry?.isVisible != true) continue;
      result.add(
        PersonalProfileModuleLayoutItem(
          moduleId: id,
          size: PersonalProfileModuleSize.three,
          position: entry?.position ?? -1,
          isVisible: entry?.isVisible ?? false,
          achievementIds:
              PersonalProfileShowcases.parseAchievements(value) ?? const [],
        ),
      );
    }
    return uniqueLayout(result, main);
  }

  static List<PersonalProfileModuleLayoutItem> remove(
    List<PersonalProfileModuleLayoutItem> layout,
    String id,
  ) {
    final index = ids.indexOf(id);
    if (index < 0) return layout;
    return [
      for (final item in layout)
        if (item.moduleId != id)
          if (ids.indexOf(item.moduleId) > index)
            PersonalProfileModuleLayoutItem(
              moduleId: ids[ids.indexOf(item.moduleId) - 1],
              size: item.size,
              isVisible: item.isVisible,
              position: item.position,
              achievementIds: ids.indexOf(item.moduleId) == 1
                  ? null
                  : item.achievementIds,
            )
          else
            item,
    ];
  }
}
