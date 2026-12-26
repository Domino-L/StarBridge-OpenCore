import 'package:flutter/foundation.dart';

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
    this.requiresTelemetry = false,
    this.hideConditionWhenEarned = false,
    this.unitKey,
    this.metricKey,
    this.target,
    this.usesCompletedContracts = false,
    this.ended = false,
    this.serverName,
    this.scmKey,
    this.serverQuality,
    this.serverCondition,
    this.serverMemory,
    this.remoteImageUrl,
    this.conditionParameters = const {},
    this.noteKey,
    this.conditionNoteKey,
    this.signature,
  });

  /// D1647: can only be earned with game telemetry. Until it is earned, the
  /// card exists only where telemetry is on and allowed to judge.
  final bool requiresTelemetry;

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
  final bool hidden, hideConditionWhenEarned, ended;
  final String? unitKey, metricKey;
  final num? target;
  final bool usesCompletedContracts;
  final String? serverName, serverCondition, serverMemory, remoteImageUrl;
  final ScmAchievementKey? scmKey;
  final String? serverQuality;
  final Map<String, String> conditionParameters;
  final String? noteKey;

  /// What counts toward the condition: one line under it in the detail,
  /// gone once earned and never shown while the card is concealed.
  final String? conditionNoteKey;

  /// 署名：原样显示，不翻译；只在已获得时出现。
  final String? signature;
  static String roman(int level) =>
      const ['', 'I', 'II', 'III', 'IV', 'V'][level];

  String localizedName(String Function(String) text) {
    final name = serverName ?? text(nameKey);
    final position = level;
    return position == null ? name : '$name · ${roman(position)}';
  }
}

enum AchievementPrerequisiteMode { strict }
