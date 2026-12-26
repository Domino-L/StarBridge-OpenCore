import 'achievement_catalog.dart';

const collectionAchievements = <AchievementDefinition>[
  AchievementDefinition(
    id: 'collection-irradiated-pearl',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    hidden: true,
    nameKey: 'achievements.pearl.name',
    conditionKey: 'achievements.pearl.condition',
    memoryKey: 'achievements.pearl.memory',
    signature: '海拉',
    earnedAsset:
        'assets/achievements/collection-irradiated-pearl-earned-192.webp',
    lockedAsset:
        'assets/achievements/collection-irradiated-pearl-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-irradiated-pearl-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-irradiated-pearl-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-weapon-master',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    target: 48,
    metricKey: 'achievements.metric.guns',
    unitKey: 'achievements.unit.guns',
    nameKey: 'achievements.weaponMaster.name',
    conditionKey: 'achievements.weaponMaster.condition',
    memoryKey: 'achievements.weaponMaster.memory',
    earnedAsset: 'assets/achievements/collection-weapon-master-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-weapon-master-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-weapon-master-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-weapon-master-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-dog-handler',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.dogHandler.name',
    conditionKey: 'achievements.dogHandler.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.dogHandler.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-dog-handler-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-dog-handler-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-dog-handler-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-dog-handler-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-worm-slayer',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.wormSlayer.name',
    conditionKey: 'achievements.wormSlayer.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.wormSlayer.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-worm-slayer-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-worm-slayer-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-worm-slayer-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-worm-slayer-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-hunter',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.hunter.name',
    conditionKey: 'achievements.hunter.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.hunter.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-hunter-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-hunter-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/collection-hunter-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/collection-hunter-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-zoologist',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.zoologist.name',
    conditionKey: 'achievements.zoologist.condition',
    memoryKey: 'achievements.zoologist.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-zoologist-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-zoologist-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-zoologist-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-zoologist-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-wild-gifts',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.wildGifts.name',
    conditionKey: 'achievements.wildGifts.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.wildGifts.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-wild-gifts-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-wild-gifts-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-wild-gifts-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-wild-gifts-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-home-grown',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.homeGrown.name',
    conditionKey: 'achievements.homeGrown.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.homeGrown.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-home-grown-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-home-grown-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-home-grown-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-home-grown-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-mind-mushrooms',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    hidden: true,
    nameKey: 'achievements.mindMushrooms.name',
    conditionKey: 'achievements.mindMushrooms.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.mindMushrooms.memory',
    signature: '海拉',
    earnedAsset:
        'assets/achievements/collection-mind-mushrooms-earned-192.webp',
    lockedAsset:
        'assets/achievements/collection-mind-mushrooms-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-mind-mushrooms-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-mind-mushrooms-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-botanist',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    hidden: true,
    nameKey: 'achievements.botanist.name',
    conditionKey: 'achievements.botanist.condition',
    memoryKey: 'achievements.botanist.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-botanist-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-botanist-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-botanist-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-botanist-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-rock-breaker',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.rockBreaker.name',
    conditionKey: 'achievements.rockBreaker.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.rockBreaker.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-rock-breaker-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-rock-breaker-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-rock-breaker-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-rock-breaker-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-more-power',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.morePower.name',
    conditionKey: 'achievements.morePower.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.morePower.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-more-power-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-more-power-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-more-power-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-more-power-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-orbital-laser',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.orbitalLaser.name',
    conditionKey: 'achievements.orbitalLaser.condition',
    conditionNoteKey: 'achievements.collectionItems.counts',
    memoryKey: 'achievements.orbitalLaser.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-orbital-laser-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-orbital-laser-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-orbital-laser-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-orbital-laser-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'collection-geologist',
    groupId: 'collection',
    groupNameKey: 'achievements.group.collection',
    nameKey: 'achievements.geologist.name',
    conditionKey: 'achievements.geologist.condition',
    memoryKey: 'achievements.geologist.memory',
    signature: '海拉',
    earnedAsset: 'assets/achievements/collection-geologist-earned-192.webp',
    lockedAsset: 'assets/achievements/collection-geologist-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/collection-geologist-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/collection-geologist-locked-512.webp',
  ),
];
