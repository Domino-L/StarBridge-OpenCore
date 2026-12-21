import 'achievement_catalog.dart';
import 'achievement_checklist_data.dart';

const contractOrisonAchievements = <AchievementDefinition>[
  AchievementDefinition(
    id: 'contract-orison-complete',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractOrisonComplete.name',
    conditionKey: 'achievements.contractOrisonComplete.condition',
    memoryKey: 'achievements.contractOrisonComplete.memory',
    earnedAsset: 'assets/achievements/contract-orison-complete-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-orison-complete-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-orison-complete-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-orison-complete-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-orison-deathless',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractOrisonDeathless.name',
    conditionKey: 'achievements.contractOrisonDeathless.condition',
    memoryKey: 'achievements.contractOrisonDeathless.memory',
    earnedAsset:
        'assets/achievements/contract-orison-deathless-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-orison-deathless-earned-512.webp',
    lockedAsset:
        'assets/achievements/contract-orison-deathless-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-orison-deathless-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-orison-swift',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractOrisonSwift.name',
    conditionKey: 'achievements.contractOrisonSwift.condition',
    memoryKey: 'achievements.contractOrisonSwift.memory',
    earnedAsset: 'assets/achievements/contract-orison-swift-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-orison-swift-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-orison-swift-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-orison-swift-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-orison-veteran',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractOrisonVeteran.name',
    conditionKey: 'achievements.contractOrisonVeteran.condition',
    memoryKey: 'achievements.contractOrisonVeteran.memory',
    earnedAsset: 'assets/achievements/contract-orison-veteran-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-orison-veteran-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-orison-veteran-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-orison-veteran-locked-512.webp',
    target: contractVeteranTarget,
  ),
];
