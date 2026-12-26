import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../achievements/achievement_catalog.dart';
import '../achievements/achievement_collection_port.dart';
import '../achievements/achievement_presentation.dart';
import 'personal_profile_showcases.dart';
import 'profile_achievement_uniqueness.dart';
import 'profile_achievement_showcase_grid.dart';

export 'profile_achievement_picker.dart' show showProfileAchievementPicker;

/// The owner's achievement collection, supplied by the composition layer so
/// the profile shares the achievements page's read instead of starting its own.
class ProfileAchievementsScope extends InheritedWidget {
  const ProfileAchievementsScope({
    required this.collection,
    required this.activate,
    required super.child,
    this.counted,
    super.key,
  });

  /// What the showcase lists and the picker offers (this app's catalog).
  final ValueListenable<AchievementCollection> collection;

  /// What the owner's numbers count: the same as the achievements page
  /// (with the SCM ones). Falls back to [collection].
  final ValueListenable<AchievementCollection>? counted;
  ValueListenable<AchievementCollection> get countedOrCollection =>
      counted ?? collection;
  final Future<void> Function() activate;

  static ProfileAchievementsScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ProfileAchievementsScope>();

  @override
  bool updateShouldNotify(ProfileAchievementsScope oldWidget) =>
      collection != oldWidget.collection || counted != oldWidget.counted;
}

typedef ProfileShownAchievement = ({
  AchievementDefinition definition,
  DateTime? earnedAt,
});

List<ProfileShownAchievement> profileEarnedAchievements(
  AchievementCollection collection,
) => [
  for (final definition in recentAchievements(
    collection.catalog.where((d) => collection.isEarned(d.id)).toList(),
    collection,
  ))
    (definition: definition, earnedAt: collection.dateFor(definition.id)),
];

/// Shows saved picks in order. Legacy series picks resolve to the highest
/// earned level, and explicit level picks keep their original identity.
List<ProfileShownAchievement> profileOwnerAchievements(
  AchievementCollection collection,
  List<String>? picks,
) {
  return profileOwnerAchievementGroups(collection, picks, const []).first;
}

/// Resolve automatic recents and legacy series before comparing actual ids.
/// Never feed these display defaults back into the stored layout.
List<List<ProfileShownAchievement>> profileOwnerAchievementGroups(
  AchievementCollection collection,
  List<String>? main,
  List<List<String>> extras,
) {
  if (!collection.isReady) return [[], for (final _ in extras) []];
  final earned = profileEarnedAchievements(collection);
  final limit = PersonalProfileShowcases.maximumAchievements;

  final byId = {for (final item in earned) item.definition.id: item};
  final bySeries = <String, ProfileShownAchievement>{};
  for (final item in earned) {
    final series = item.definition.seriesId;
    if (series == null) continue;
    if (item.definition.level! > (bySeries[series]?.definition.level ?? 0)) {
      bySeries[series] = item;
    }
  }
  Iterable<ProfileShownAchievement> resolve(List<String> ids) => [
    for (final id in ids) ?(byId[id] ?? bySeries[id]),
  ];
  return uniqueAchievementGroups<ProfileShownAchievement>(
    [
      main == null || main.isEmpty ? earned.take(limit) : resolve(main),
      for (final group in extras) resolve(group),
    ],
    (item) => item.definition.id,
  ).map((group) => group.take(limit).toList()).toList();
}

List<ProfileShownAchievement> profileVisitorAchievements(
  List<PersonalProfilePublicAchievement> items,
) {
  final byId = {
    for (final definition in achievementCatalog) definition.id: definition,
  };
  return [
    for (final item in items)
      if (byId[item.id] case final definition?)
        (definition: definition, earnedAt: item.earnedAt),
  ];
}

String profileAchievementName(
  BuildContext context,
  AchievementDefinition definition,
) => achievementDisplayName(definition, AppStrings.of(context));

/// One large achievement and up to eight small ones (accepted preview).
class ProfileAchievementShowcase extends StatelessWidget {
  const ProfileAchievementShowcase({
    required this.items,
    this.isSelf = false,
    this.onEmpty,
    super.key,
  });
  final List<ProfileShownAchievement> items;
  final bool isSelf;
  final ValueChanged<int>? onEmpty;
  @override
  Widget build(BuildContext context) =>
      ProfileAchievementGrid(items: items, isSelf: isSelf, onEmpty: onEmpty);
}
