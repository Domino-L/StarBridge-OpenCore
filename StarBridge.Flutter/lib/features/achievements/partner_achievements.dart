import 'achievement_definition.dart';

// D1660/D1691: the two-player cards live in the adventures group (no group of
// their own). Two pairs: wreck-a-ship (Man! / Legendary Captain) and revive
// (Good Hands / Back from the Brink). Card art drawn 12-19; the crash pair's and
// the revive pair's rules are not wired yet, so achievement_catalog.dart must not
// list these cards until they can be earned (D1705: planned for 0.8.0).
const partnerAchievements = <AchievementDefinition>[
  AchievementDefinition(
    id: 'partners-man',
    groupId: 'adventures',
    groupNameKey: 'achievements.group.adventures',
    hidden: true,
    hideConditionWhenEarned: true,
    nameKey: 'achievements.partnersMan.name',
    conditionKey: 'achievements.partnersMan.condition',
    memoryKey: 'achievements.partnersMan.memory',
    earnedAsset: 'assets/achievements/partners-man-earned-192.webp',
    lockedAsset: 'assets/achievements/partners-man-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/partners-man-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/partners-man-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'partners-legend-captain',
    groupId: 'adventures',
    groupNameKey: 'achievements.group.adventures',
    hidden: true,
    hideConditionWhenEarned: true,
    nameKey: 'achievements.partnersCaptain.name',
    conditionKey: 'achievements.partnersCaptain.condition',
    memoryKey: 'achievements.partnersCaptain.memory',
    earnedAsset: 'assets/achievements/partners-legend-captain-earned-192.webp',
    lockedAsset: 'assets/achievements/partners-legend-captain-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/partners-legend-captain-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/partners-legend-captain-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'partners-medic',
    groupId: 'adventures',
    groupNameKey: 'achievements.group.adventures',
    hidden: true,
    hideConditionWhenEarned: true,
    nameKey: 'achievements.partnersMedic.name',
    conditionKey: 'achievements.partnersMedic.condition',
    memoryKey: 'achievements.partnersMedic.memory',
    earnedAsset: 'assets/achievements/partners-medic-earned-192.webp',
    lockedAsset: 'assets/achievements/partners-medic-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/partners-medic-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/partners-medic-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'partners-revived',
    groupId: 'adventures',
    groupNameKey: 'achievements.group.adventures',
    hidden: true,
    hideConditionWhenEarned: true,
    nameKey: 'achievements.partnersRevived.name',
    conditionKey: 'achievements.partnersRevived.condition',
    memoryKey: 'achievements.partnersRevived.memory',
    earnedAsset: 'assets/achievements/partners-revived-earned-192.webp',
    lockedAsset: 'assets/achievements/partners-revived-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/partners-revived-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/partners-revived-locked-512.webp',
  ),
];
