import 'package:flutter/foundation.dart';

import 'achievement_checklist_data.dart';
import 'contract_orison_achievements.dart';
import 'contract_total_achievements.dart';
import 'scm_achievement_key.dart';

enum AchievementSource { bridge, scm }

enum AchievementRarity { common, rare, epic, legendary }

@immutable
final class AchievementDefinition {
  final List<String> prerequisites;
  final AchievementPrerequisiteMode prerequisiteMode;

  const AchievementDefinition({
    required this.id,
    required this.nameKey,
    required this.conditionKey,
    required this.memoryKey,
    required this.earnedAsset,
    required this.lockedAsset,
    this.prerequisites = const [],
    this.prerequisiteMode = AchievementPrerequisiteMode.strict,
    this.earnedDetailAsset,
    this.lockedDetailAsset,
    this.seriesId,
    this.level,
    this.groupId = 'journey',
    this.groupNameKey = 'achievements.group.journey',
    this.source = AchievementSource.bridge,
    this.rarity,
    this.hidden = false,
    this.hiddenLockedAsset,
    this.unitKey,
    this.metricKey,
    this.target,
    this.usesCompletedContracts = false,
    this.ended = false,
    this.serverName,
    this.scmKey,
    this.serverCondition,
    this.serverMemory,
    this.remoteImageUrl,
    this.conditionParameters = const {},
    this.noteKey,
  });

  final String id;
  final String nameKey;
  final String conditionKey;
  final String memoryKey;
  final String earnedAsset;
  final String lockedAsset;

  /// 大图（512 像素）：详情页或高 DPI 下物理尺寸超过 192 像素时用；
  /// 没有就一直用 [earnedAsset] / [lockedAsset]。
  final String? earnedDetailAsset, lockedDetailAsset;

  /// 按实际物理边长选图：小于等于 192 像素用列表图，否则用大图。
  String artAsset({
    required bool earned,
    required double logicalSize,
    required double devicePixelRatio,
  }) {
    final detail = earned ? earnedDetailAsset : lockedDetailAsset;
    return detail == null || logicalSize * devicePixelRatio <= 192
        ? (earned ? earnedAsset : lockedAsset)
        : detail;
  }

  final String? seriesId;
  final int? level;
  final String groupId, groupNameKey;
  final AchievementSource source;
  final AchievementRarity? rarity;
  final bool hidden, ended;
  final String? hiddenLockedAsset, unitKey, metricKey;
  final num? target;
  final bool usesCompletedContracts;
  final String? serverName, serverCondition, serverMemory, remoteImageUrl;
  final ScmAchievementKey? scmKey;
  final Map<String, String> conditionParameters;
  final String? noteKey;
  static String roman(int level) =>
      const ['', 'I', 'II', 'III', 'IV', 'V'][level];

  String localizedName(String Function(String) text) {
    final name = serverName ?? text(nameKey);
    final position = level;
    return position == null ? name : '$name · ${roman(position)}';
  }
}

enum AchievementPrerequisiteMode { strict }

// Catalog order is independent of selection. Future additions belong here;
// opening an inspector must never insert content into either collection list.
const achievementCatalog = <AchievementDefinition>[
  AchievementDefinition(
    id: 'first-entry',
    nameKey: 'achievements.firstEntry.name',
    conditionKey: 'achievements.firstEntry.condition',
    memoryKey: 'achievements.firstEntry.memory',
    earnedAsset: 'assets/achievements/first-entry-earned.png',
    lockedAsset: 'assets/achievements/first-entry-locked.png',
  ),
  // First occurrence determines group order: Journey, Contracts, Flight School, then Hangar.
  // New journey and TSG art (11-05 paired delivery) has its own earned and locked sets;
  // contract-first uses the 11-05 voucher art, confirmed final by the user on 11-07.
  AchievementDefinition(
    id: 'contract-first',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractFirst.name',
    conditionKey: 'achievements.contractFirst.condition',
    memoryKey: 'achievements.contractFirst.memory',
    earnedAsset: 'assets/achievements/contract-first-earned-192.webp',
    earnedDetailAsset: 'assets/achievements/contract-first-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-first-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/contract-first-locked-512.webp',
  ),
  ...contractTotalAchievements,
  AchievementDefinition(
    id: 'contract-tsg-lead',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractTsgLead.name',
    conditionKey: 'achievements.contractTsgLead.condition',
    memoryKey: 'achievements.contractTsgLead.memory',
    earnedAsset: 'assets/achievements/contract-tsg-lead-earned-192.webp',
    earnedDetailAsset: 'assets/achievements/contract-tsg-lead-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-tsg-lead-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/contract-tsg-lead-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-tsg-complete',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractTsgComplete.name',
    conditionKey: 'achievements.contractTsgComplete.condition',
    memoryKey: 'achievements.contractTsgComplete.memory',
    earnedAsset: 'assets/achievements/contract-tsg-complete-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-tsg-complete-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-tsg-complete-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-tsg-complete-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-tsg-swift',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractTsgSwift.name',
    conditionKey: 'achievements.contractTsgSwift.condition',
    memoryKey: 'achievements.contractTsgSwift.memory',
    earnedAsset: 'assets/achievements/contract-tsg-swift-earned-192.webp',
    earnedDetailAsset: 'assets/achievements/contract-tsg-swift-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-tsg-swift-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/contract-tsg-swift-locked-512.webp',
    // TODO: Confirm the time limit with the user and align with the server constant.
    conditionParameters: {'minutes': '90'},
    noteKey: 'achievements.contractTsgSwift.note',
  ),
  AchievementDefinition(
    id: 'contract-tsg-deathless',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractTsgDeathless.name',
    conditionKey: 'achievements.contractTsgDeathless.condition',
    memoryKey: 'achievements.contractTsgDeathless.memory',
    earnedAsset: 'assets/achievements/contract-tsg-deathless-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-tsg-deathless-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-tsg-deathless-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-tsg-deathless-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-tsg-veteran',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractTsgVeteran.name',
    conditionKey: 'achievements.contractTsgVeteran.condition',
    memoryKey: 'achievements.contractTsgVeteran.memory',
    earnedAsset: 'assets/achievements/contract-tsg-veteran-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-tsg-veteran-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-tsg-veteran-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-tsg-veteran-locked-512.webp',
    target: contractVeteranTarget,
  ),
  AchievementDefinition(
    id: 'contract-hyperion-open',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractHyperionOpen.name',
    conditionKey: 'achievements.contractHyperionOpen.condition',
    memoryKey: 'achievements.contractHyperionOpen.memory',
    earnedAsset: 'assets/achievements/contract-hyperion-open-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-hyperion-open-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-hyperion-open-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-hyperion-open-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-hyperion-lead',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractHyperionLead.name',
    conditionKey: 'achievements.contractHyperionLead.condition',
    memoryKey: 'achievements.contractHyperionLead.memory',
    earnedAsset: 'assets/achievements/contract-hyperion-lead-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-hyperion-lead-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-hyperion-lead-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-hyperion-lead-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-hyperion-deathless',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractHyperionDeathless.name',
    conditionKey: 'achievements.contractHyperionDeathless.condition',
    memoryKey: 'achievements.contractHyperionDeathless.memory',
    earnedAsset:
        'assets/achievements/contract-hyperion-deathless-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-hyperion-deathless-earned-512.webp',
    lockedAsset:
        'assets/achievements/contract-hyperion-deathless-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-hyperion-deathless-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-hyperion-swift',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractHyperionSwift.name',
    conditionKey: 'achievements.contractHyperionSwift.condition',
    memoryKey: 'achievements.contractHyperionSwift.memory',
    earnedAsset: 'assets/achievements/contract-hyperion-swift-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-hyperion-swift-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-hyperion-swift-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-hyperion-swift-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-hyperion-veteran',
    groupId: 'contract',
    groupNameKey: 'achievements.group.contract',
    nameKey: 'achievements.contractHyperionVeteran.name',
    conditionKey: 'achievements.contractHyperionVeteran.condition',
    memoryKey: 'achievements.contractHyperionVeteran.memory',
    earnedAsset:
        'assets/achievements/contract-hyperion-veteran-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-hyperion-veteran-earned-512.webp',
    lockedAsset:
        'assets/achievements/contract-hyperion-veteran-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-hyperion-veteran-locked-512.webp',
    target: contractVeteranTarget,
  ),
  ...contractOrisonAchievements,
  AchievementDefinition(
    id: 'contract-gauntlet-1',
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.1.name',
    conditionKey: 'achievements.gauntlet.1.condition',
    memoryKey: '',
    earnedAsset: 'assets/achievements/contract-gauntlet-1-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-1-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-gauntlet-1-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-1-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-gauntlet-2',
    prerequisites: ['contract-gauntlet-1'],
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.2.name',
    conditionKey: 'achievements.gauntlet.2.condition',
    memoryKey: '',
    earnedAsset: 'assets/achievements/contract-gauntlet-2-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-2-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-gauntlet-2-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-2-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-gauntlet-3',
    prerequisites: ['contract-gauntlet-2'],
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.3.name',
    conditionKey: 'achievements.gauntlet.3.condition',
    memoryKey: '',
    earnedAsset: 'assets/achievements/contract-gauntlet-3-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-3-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-gauntlet-3-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-3-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-gauntlet-4',
    prerequisites: ['contract-gauntlet-3'],
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.4.name',
    conditionKey: 'achievements.gauntlet.4.condition',
    memoryKey: '',
    earnedAsset: 'assets/achievements/contract-gauntlet-4-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-4-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-gauntlet-4-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-4-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-gauntlet-5',
    prerequisites: ['contract-gauntlet-4'],
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.5.name',
    conditionKey: 'achievements.gauntlet.5.condition',
    memoryKey: '',
    earnedAsset: 'assets/achievements/contract-gauntlet-5-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-5-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-gauntlet-5-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-5-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-gauntlet-6',
    prerequisites: ['contract-gauntlet-5'],
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.6.name',
    conditionKey: 'achievements.gauntlet.6.condition',
    memoryKey: '',
    earnedAsset: 'assets/achievements/contract-gauntlet-6-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-6-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-gauntlet-6-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-6-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-gauntlet-7',
    prerequisites: ['contract-gauntlet-6'],
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.7.name',
    conditionKey: 'achievements.gauntlet.7.condition',
    memoryKey: '',
    earnedAsset: 'assets/achievements/contract-gauntlet-7-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-7-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-gauntlet-7-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-7-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-gauntlet-8',
    prerequisites: ['contract-gauntlet-7'],
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.8.name',
    conditionKey: 'achievements.gauntlet.8.condition',
    memoryKey: '',
    earnedAsset: 'assets/achievements/contract-gauntlet-8-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-8-earned-512.webp',
    lockedAsset: 'assets/achievements/contract-gauntlet-8-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-8-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'contract-gauntlet-graduate',
    prerequisites: [
      'contract-gauntlet-1',
      'contract-gauntlet-2',
      'contract-gauntlet-3',
      'contract-gauntlet-4',
      'contract-gauntlet-5',
      'contract-gauntlet-6',
      'contract-gauntlet-7',
      'contract-gauntlet-8',
    ],
    groupId: 'flight-school',
    groupNameKey: 'achievements.group.flightSchool',
    nameKey: 'achievements.gauntlet.graduate.name',
    conditionKey: 'achievements.gauntlet.graduate.condition',
    memoryKey: '',
    earnedAsset:
        'assets/achievements/contract-gauntlet-graduate-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/contract-gauntlet-graduate-earned-512.webp',
    lockedAsset:
        'assets/achievements/contract-gauntlet-graduate-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/contract-gauntlet-graduate-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'hangar-home-1',
    seriesId: 'hangar-home',
    level: 1,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.ships',
    metricKey: 'achievements.metric.ships',
    nameKey: 'achievements.home.name',
    conditionKey: 'achievements.home.condition',
    conditionParameters: {'count': '1'},
    memoryKey: 'achievements.home.memory',
    earnedAsset: 'assets/achievements/home-1-192.webp',
    earnedDetailAsset: 'assets/achievements/home-1-512.webp',
    lockedAsset: 'assets/achievements/home-1-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/home-1-locked-512.webp',
    target: 1,
  ),
  AchievementDefinition(
    id: 'hangar-home-2',
    seriesId: 'hangar-home',
    level: 2,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.ships',
    metricKey: 'achievements.metric.ships',
    nameKey: 'achievements.home.name',
    conditionKey: 'achievements.home.condition',
    conditionParameters: {'count': '3'},
    memoryKey: 'achievements.home.memory',
    earnedAsset: 'assets/achievements/home-2-192.webp',
    earnedDetailAsset: 'assets/achievements/home-2-512.webp',
    lockedAsset: 'assets/achievements/home-2-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/home-2-locked-512.webp',
    target: 3,
  ),
  AchievementDefinition(
    id: 'hangar-home-3',
    seriesId: 'hangar-home',
    level: 3,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.ships',
    metricKey: 'achievements.metric.ships',
    nameKey: 'achievements.home.name',
    conditionKey: 'achievements.home.condition',
    conditionParameters: {'count': '5'},
    memoryKey: 'achievements.home.memory',
    earnedAsset: 'assets/achievements/home-3-192.webp',
    earnedDetailAsset: 'assets/achievements/home-3-512.webp',
    lockedAsset: 'assets/achievements/home-3-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/home-3-locked-512.webp',
    target: 5,
  ),
  AchievementDefinition(
    id: 'hangar-home-4',
    seriesId: 'hangar-home',
    level: 4,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.ships',
    metricKey: 'achievements.metric.ships',
    nameKey: 'achievements.home.name',
    conditionKey: 'achievements.home.condition',
    conditionParameters: {'count': '10'},
    memoryKey: 'achievements.home.memory',
    earnedAsset: 'assets/achievements/home-4-192.webp',
    earnedDetailAsset: 'assets/achievements/home-4-512.webp',
    lockedAsset: 'assets/achievements/home-4-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/home-4-locked-512.webp',
    target: 10,
  ),
  AchievementDefinition(
    id: 'hangar-home-5',
    seriesId: 'hangar-home',
    level: 5,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.ships',
    metricKey: 'achievements.metric.ships',
    nameKey: 'achievements.home.name',
    conditionKey: 'achievements.home.condition',
    conditionParameters: {'count': '20'},
    memoryKey: 'achievements.home.memory',
    earnedAsset: 'assets/achievements/home-5-192.webp',
    earnedDetailAsset: 'assets/achievements/home-5-512.webp',
    lockedAsset: 'assets/achievements/home-5-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/home-5-locked-512.webp',
    target: 20,
  ),
  AchievementDefinition(
    id: 'hangar-collection-1',
    seriesId: 'hangar-collection',
    level: 1,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.models',
    metricKey: 'achievements.metric.models',
    nameKey: 'achievements.collection.name',
    conditionKey: 'achievements.collection.condition',
    conditionParameters: {'count': '3'},
    memoryKey: 'achievements.collection.memory',
    earnedAsset: 'assets/achievements/collection-1-192.webp',
    earnedDetailAsset: 'assets/achievements/collection-1-512.webp',
    lockedAsset: 'assets/achievements/collection-1-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/collection-1-locked-512.webp',
    target: 3,
  ),
  AchievementDefinition(
    id: 'hangar-collection-2',
    seriesId: 'hangar-collection',
    level: 2,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.models',
    metricKey: 'achievements.metric.models',
    nameKey: 'achievements.collection.name',
    conditionKey: 'achievements.collection.condition',
    conditionParameters: {'count': '5'},
    memoryKey: 'achievements.collection.memory',
    earnedAsset: 'assets/achievements/collection-2-192.webp',
    earnedDetailAsset: 'assets/achievements/collection-2-512.webp',
    lockedAsset: 'assets/achievements/collection-2-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/collection-2-locked-512.webp',
    target: 5,
  ),
  AchievementDefinition(
    id: 'hangar-collection-3',
    seriesId: 'hangar-collection',
    level: 3,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.models',
    metricKey: 'achievements.metric.models',
    nameKey: 'achievements.collection.name',
    conditionKey: 'achievements.collection.condition',
    conditionParameters: {'count': '8'},
    memoryKey: 'achievements.collection.memory',
    earnedAsset: 'assets/achievements/collection-3-192.webp',
    earnedDetailAsset: 'assets/achievements/collection-3-512.webp',
    lockedAsset: 'assets/achievements/collection-3-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/collection-3-locked-512.webp',
    target: 8,
  ),
  AchievementDefinition(
    id: 'hangar-collection-4',
    seriesId: 'hangar-collection',
    level: 4,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.models',
    metricKey: 'achievements.metric.models',
    nameKey: 'achievements.collection.name',
    conditionKey: 'achievements.collection.condition',
    conditionParameters: {'count': '12'},
    memoryKey: 'achievements.collection.memory',
    earnedAsset: 'assets/achievements/collection-4-192.webp',
    earnedDetailAsset: 'assets/achievements/collection-4-512.webp',
    lockedAsset: 'assets/achievements/collection-4-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/collection-4-locked-512.webp',
    target: 12,
  ),
  AchievementDefinition(
    id: 'hangar-collection-5',
    seriesId: 'hangar-collection',
    level: 5,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.models',
    metricKey: 'achievements.metric.models',
    nameKey: 'achievements.collection.name',
    conditionKey: 'achievements.collection.condition',
    conditionParameters: {'count': '20'},
    memoryKey: 'achievements.collection.memory',
    earnedAsset: 'assets/achievements/collection-5-192.webp',
    earnedDetailAsset: 'assets/achievements/collection-5-512.webp',
    lockedAsset: 'assets/achievements/collection-5-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/collection-5-locked-512.webp',
    target: 20,
  ),
  AchievementDefinition(
    id: 'hangar-paths-1',
    seriesId: 'hangar-paths',
    level: 1,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.roles',
    metricKey: 'achievements.metric.roles',
    nameKey: 'achievements.paths.name',
    conditionKey: 'achievements.paths.condition',
    conditionParameters: {'count': '2'},
    memoryKey: 'achievements.paths.memory',
    earnedAsset: 'assets/achievements/paths-1-192.webp',
    earnedDetailAsset: 'assets/achievements/paths-1-512.webp',
    lockedAsset: 'assets/achievements/paths-1-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/paths-1-locked-512.webp',
    target: 2,
  ),
  AchievementDefinition(
    id: 'hangar-paths-2',
    seriesId: 'hangar-paths',
    level: 2,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.roles',
    metricKey: 'achievements.metric.roles',
    nameKey: 'achievements.paths.name',
    conditionKey: 'achievements.paths.condition',
    conditionParameters: {'count': '3'},
    memoryKey: 'achievements.paths.memory',
    earnedAsset: 'assets/achievements/paths-2-192.webp',
    earnedDetailAsset: 'assets/achievements/paths-2-512.webp',
    lockedAsset: 'assets/achievements/paths-2-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/paths-2-locked-512.webp',
    target: 3,
  ),
  AchievementDefinition(
    id: 'hangar-paths-3',
    seriesId: 'hangar-paths',
    level: 3,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.roles',
    metricKey: 'achievements.metric.roles',
    nameKey: 'achievements.paths.name',
    conditionKey: 'achievements.paths.condition',
    conditionParameters: {'count': '4'},
    memoryKey: 'achievements.paths.memory',
    earnedAsset: 'assets/achievements/paths-3-192.webp',
    earnedDetailAsset: 'assets/achievements/paths-3-512.webp',
    lockedAsset: 'assets/achievements/paths-3-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/paths-3-locked-512.webp',
    target: 4,
  ),
  AchievementDefinition(
    id: 'hangar-paths-4',
    seriesId: 'hangar-paths',
    level: 4,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.roles',
    metricKey: 'achievements.metric.roles',
    nameKey: 'achievements.paths.name',
    conditionKey: 'achievements.paths.condition',
    conditionParameters: {'count': '5'},
    memoryKey: 'achievements.paths.memory',
    earnedAsset: 'assets/achievements/paths-4-192.webp',
    earnedDetailAsset: 'assets/achievements/paths-4-512.webp',
    lockedAsset: 'assets/achievements/paths-4-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/paths-4-locked-512.webp',
    target: 5,
  ),
  AchievementDefinition(
    id: 'hangar-paths-5',
    seriesId: 'hangar-paths',
    level: 5,
    groupId: 'hangar',
    groupNameKey: 'achievements.group.hangar',
    unitKey: 'achievements.unit.roles',
    metricKey: 'achievements.metric.roles',
    nameKey: 'achievements.paths.name',
    conditionKey: 'achievements.paths.condition',
    conditionParameters: {'count': '6'},
    memoryKey: 'achievements.paths.memory',
    earnedAsset: 'assets/achievements/paths-5-192.webp',
    earnedDetailAsset: 'assets/achievements/paths-5-512.webp',
    lockedAsset: 'assets/achievements/paths-5-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/paths-5-locked-512.webp',
    target: 6,
  ),
  // 斯坦顿四城抵达（0.7.3）：Host 只认游戏日志里已确认的当前位置，
  // 由星桥自己的服务器登记；四城齐了服务器再给“巡礼斯坦顿”。
  // 图：用户 10-29 定稿的交付包（StarBridge-Stanton-Journey-Client-v1），
  // 192 列表图 + 512 详情图，未解锁版是独立的中性黑灰文件。
  AchievementDefinition(
    id: 'journey-lorville',
    nameKey: 'achievements.lorville.name',
    conditionKey: 'achievements.lorville.condition',
    memoryKey: 'achievements.lorville.memory',
    earnedAsset: 'assets/achievements/journey-lorville-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-lorville-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/journey-lorville-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/journey-lorville-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'journey-area18',
    nameKey: 'achievements.area18.name',
    conditionKey: 'achievements.area18.condition',
    memoryKey: 'achievements.area18.memory',
    earnedAsset: 'assets/achievements/journey-area18-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-area18-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/journey-area18-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/journey-area18-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'journey-orison',
    nameKey: 'achievements.orison.name',
    conditionKey: 'achievements.orison.condition',
    memoryKey: 'achievements.orison.memory',
    earnedAsset: 'assets/achievements/journey-orison-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-orison-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/journey-orison-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/journey-orison-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'journey-new-babbage',
    nameKey: 'achievements.newBabbage.name',
    conditionKey: 'achievements.newBabbage.condition',
    memoryKey: 'achievements.newBabbage.memory',
    earnedAsset: 'assets/achievements/journey-new-babbage-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-new-babbage-locked-192.webp',
    earnedDetailAsset:
        'assets/achievements/journey-new-babbage-earned-512.webp',
    lockedDetailAsset:
        'assets/achievements/journey-new-babbage-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'journey-stanton',
    unitKey: 'achievements.unit.cities',
    metricKey: 'achievements.metric.cities',
    nameKey: 'achievements.stanton.name',
    conditionKey: 'achievements.stanton.condition',
    memoryKey: 'achievements.stanton.memory',
    earnedAsset: 'assets/achievements/journey-stanton-earned-192.webp',
    lockedAsset: 'assets/achievements/journey-stanton-locked-192.webp',
    earnedDetailAsset: 'assets/achievements/journey-stanton-earned-512.webp',
    lockedDetailAsset: 'assets/achievements/journey-stanton-locked-512.webp',
    target: 4,
  ),
  AchievementDefinition(
    id: 'journey-levski',
    nameKey: 'achievements.levski.name',
    conditionKey: 'achievements.levski.condition',
    memoryKey: 'achievements.levski.memory',
    earnedAsset: 'assets/achievements/journey-levski-earned-192.webp',
    earnedDetailAsset: 'assets/achievements/journey-levski-earned-512.webp',
    lockedAsset: 'assets/achievements/journey-levski-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/journey-levski-locked-512.webp',
  ),
  AchievementDefinition(
    id: 'journey-pyro-majors',
    unitKey: 'achievements.unit.stations',
    metricKey: 'achievements.metric.stations',
    nameKey: 'achievements.pyroMajors.name',
    conditionKey: 'achievements.pyroMajors.condition',
    memoryKey: 'achievements.pyroMajors.memory',
    earnedAsset: 'assets/achievements/journey-pyro-majors-earned-192.webp',
    earnedDetailAsset:
        'assets/achievements/journey-pyro-majors-earned-512.webp',
    lockedAsset: 'assets/achievements/journey-pyro-majors-locked-192.webp',
    lockedDetailAsset:
        'assets/achievements/journey-pyro-majors-locked-512.webp',
    target: 3,
  ),
  AchievementDefinition(
    id: 'journey-pyro-all',
    unitKey: 'achievements.unit.stations',
    metricKey: 'achievements.metric.stations',
    nameKey: 'achievements.pyroAll.name',
    conditionKey: 'achievements.pyroAll.condition',
    memoryKey: 'achievements.pyroAll.memory',
    earnedAsset: 'assets/achievements/journey-pyro-all-earned-192.webp',
    earnedDetailAsset: 'assets/achievements/journey-pyro-all-earned-512.webp',
    lockedAsset: 'assets/achievements/journey-pyro-all-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/journey-pyro-all-locked-512.webp',
    target: 11,
  ),
  AchievementDefinition(
    id: 'journey-grimhex',
    nameKey: 'achievements.grimhex.name',
    conditionKey: 'achievements.grimhex.condition',
    memoryKey: 'achievements.grimhex.memory',
    earnedAsset: 'assets/achievements/journey-grimhex-earned-192.webp',
    earnedDetailAsset: 'assets/achievements/journey-grimhex-earned-512.webp',
    lockedAsset: 'assets/achievements/journey-grimhex-locked-192.webp',
    lockedDetailAsset: 'assets/achievements/journey-grimhex-locked-512.webp',
    groupId: 'journey',
  ),
];
