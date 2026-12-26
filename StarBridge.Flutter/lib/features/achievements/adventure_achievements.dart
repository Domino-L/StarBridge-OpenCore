import 'achievement_catalog.dart';

const adventureAchievements = <AchievementDefinition>[
  AchievementDefinition(
    id: 'journey-fatal-collision',
    groupId: 'adventures',
    groupNameKey: 'achievements.group.adventures',
    hidden: true,
    hideConditionWhenEarned: true,
    nameKey: 'achievements.fatalCollision.name',
    conditionKey: 'achievements.fatalCollision.condition',
    memoryKey: 'achievements.fatalCollision.memory',
    signature: 'S.G.Winterlight',
    earnedAsset: 'assets/achievements/journey-fatal-collision-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-fatal-collision-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/journey-fatal-collision-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/journey-fatal-collision-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'journey-narrow-escape',
    groupId: 'adventures',
    groupNameKey: 'achievements.group.adventures',
    hidden: true,
    hideConditionWhenEarned: true,
    nameKey: 'achievements.narrowEscape.name',
    conditionKey: 'achievements.narrowEscape.condition',
    memoryKey: 'achievements.narrowEscape.memory',
    earnedAsset: 'assets/achievements/journey-narrow-escape-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-narrow-escape-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/journey-narrow-escape-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/journey-narrow-escape-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'journey-last-drink',
    groupId: 'adventures',
    groupNameKey: 'achievements.group.adventures',
    hidden: true,
    requiresTelemetry: true,
    nameKey: 'achievements.lastDrink.name',
    conditionKey: 'achievements.lastDrink.condition',
    memoryKey: 'achievements.lastDrink.memory',
    earnedAsset: 'assets/achievements/journey-last-drink-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-last-drink-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/journey-last-drink-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/journey-last-drink-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'journey-first-death',
    groupId: 'adventures',
    groupNameKey: 'achievements.group.adventures',
    hidden: true,
    hideConditionWhenEarned: true,
    nameKey: 'achievements.firstDeath.name',
    conditionKey: 'achievements.firstDeath.condition',
    memoryKey: 'achievements.firstDeath.memory',
    signature: '千禧',
    earnedAsset: 'assets/achievements/journey-first-death-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-first-death-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/journey-first-death-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/journey-first-death-locked-512.webp',
  ),
];
