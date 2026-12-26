import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../achievements/achievement_collection_port.dart';
import '../gameplay_time/gameplay_time_controller.dart';
import 'personal_profile_achievement_showcase.dart';
import 'personal_profile_models.dart';
import 'personal_profile_module_surface.dart';
import 'personal_profile_showcase_frame.dart';
import 'personal_profile_showcases.dart';
import 'profile_showcase_extensions.dart';
import '../achievements/achievement_catalog.dart';

/// Builds a showcase-only item of the single column. Null when there is
/// nothing to show this viewer outside editing (the column skips it).
Widget? buildProfileShowcaseItem(
  BuildContext context, {
  required String id,
  required PersonalProfileProjection projection,
  required bool editing,
  required bool isVisitor,
  required bool includeLocalTime,
  bool visitorView = false,
  GameplayTimeController? gameplayTime,
  List<String>? achievementPicks,
  List<List<String>>? achievementExtras,
  ValueChanged<int>? onEmpty,
  Widget? controls,
}) {
  final strings = AppStrings.of(context);
  Widget band(String titleKey, Widget child, {StarBridgeIconSemantic? icon}) =>
      PersonalProfileModuleSurface(
        icon: icon ?? StarBridgeIconSemantic.profile,
        titleKey: titleKey,
        headerTrailing: controls,
        child: child,
      );
  switch (id) {
    case final key when ProfileAchievementSlots.ids.contains(key):
      final index = ProfileAchievementSlots.ids.indexOf(key);
      final extra = index > 0;
      final extras =
          achievementExtras ??
          ProfileAchievementSlots.groups(projection.moduleLayout);
      if (isVisitor) {
        // Only what the server returned for this viewer; never local data.
        final items = extra
            ? <ProfileShownAchievement>[
                for (final pick
                    in extras.elementAtOrNull(index - 1) ?? const <String>[])
                  if (achievementCatalog.where((d) => d.id == pick).firstOrNull
                      case final definition?)
                    (definition: definition, earnedAt: null),
              ]
            : profileVisitorAchievements(
                projection.showcaseData.publicAchievements ?? const [],
              );
        if (items.isEmpty) return null;
        return band(
          'profile.showcase.achievements',
          ProfileAchievementShowcase(items: items),
          icon: StarBridgeIconSemantic.achievement,
        );
      }
      final scope = ProfileAchievementsScope.of(context);
      if (scope == null) {
        return editing
            ? band(
                'profile.showcase.achievements',
                ProfileCaption(
                  strings.text('profile.achievements.unavailable'),
                ),
                icon: StarBridgeIconSemantic.achievement,
              )
            : null;
      }
      return ValueListenableBuilder<AchievementCollection>(
        valueListenable: scope.collection,
        builder: (context, collection, _) {
          final items =
              profileOwnerAchievementGroups(
                collection,
                achievementPicks,
                extras,
              ).elementAtOrNull(index) ??
              const <ProfileShownAchievement>[];
          if (visitorView && items.isEmpty) return const SizedBox.shrink();
          return band(
            'profile.showcase.achievements',
            collection.isReady
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!visitorView)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(
                            '${items.length} / ${PersonalProfileShowcases.maximumAchievements}',
                          ),
                        ),
                      ProfileAchievementShowcase(
                        items: items,
                        isSelf: !visitorView,
                        onEmpty: onEmpty,
                      ),
                    ],
                  )
                : ProfileCaption(
                    strings.text('profile.achievements.unavailable'),
                  ),
            icon: StarBridgeIconSemantic.achievement,
          );
        },
      );
  }
  return null;
}
