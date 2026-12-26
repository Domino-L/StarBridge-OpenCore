import 'package:flutter/material.dart';

import '../../app/localization/achievement_scm_names.dart';
import '../../app/localization/app_strings.dart';
import 'achievement_catalog.dart';
import 'achievement_collection_port.dart';
import 'journey_station_markers.dart';

/// Display name in the current language: SCM titles use the translation
/// table (falling back to the source title); hangar levels keep " · III".
String achievementDisplayName(
  AchievementDefinition definition,
  AppStrings strings,
) {
  final name = _achievementBaseName(definition, strings);
  final level = definition.level;
  return level == null ? name : '$name · ${AchievementDefinition.roman(level)}';
}

String _achievementBaseName(
  AchievementDefinition definition,
  AppStrings strings,
) {
  final sourceName = definition.serverName;
  if (sourceName == null) return strings.text(definition.nameKey);
  return definition.source == AchievementSource.scm
      ? scmAchievementName(
          definition.scmKey,
          sourceName,
          strings.locale.toLanguageTag(),
        )
      : sourceName;
}

/// Read-only presentation of confirmed awards. Progress never grants an award.
final class AchievementPresentation {
  const AchievementPresentation(this.definition, this.collection, this.strings);
  final AchievementDefinition definition;
  final AchievementCollection collection;
  final AppStrings strings;
  bool get earned => journeyCollectionMarkers.containsKey(definition.id)
      ? collection.isConfirmed(definition.id) &&
            collection.earnedAt.containsKey(definition.id)
      : collection.isEarned(definition.id);
  bool get concealed => definition.hidden && !earned;
  num? get peak => _confirmedPeak ?? (_startsAtZero ? 0 : null);

  num? get _confirmedPeak {
    if (definition.usesCompletedContracts) {
      return collection.completedContracts?.clamp(0, definition.target!);
    }
    final markers = journeyCollectionMarkers[definition.id];
    if (markers == null) {
      return collection.progressFor(definition.seriesId ?? definition.id);
    }
    if (!collection.isConfirmed(definition.id)) return null;
    // Only server-confirmed station markers count, even after the collection is earned.
    final reached = markers.where(collection.earnedAt.containsKey).length;
    return reached == 0 ? null : reached;
  }

  /// A confirmed, not yet started achievement with a known total shows 0 / N
  /// instead of "not synced" (user 11-11: "没到过就显示进度条为0吧，比如0/3这样").
  /// Hangar progress only appears after the hangar has been read.
  bool get _startsAtZero =>
      collection.isConfirmed(definition.id) &&
      !earned &&
      !definition.ended &&
      !definition.usesCompletedContracts &&
      definition.seriesId == null &&
      definition.target != null;

  /// Wording when a hangar series has no read count yet.
  String get seriesPending => strings.text('achievements.hangarPending');

  String get name => concealed
      ? strings.text('achievements.hidden')
      : achievementDisplayName(definition, strings);

  bool matchesSearch(String query) {
    if (name.toLowerCase().contains(query)) return true;
    if (concealed) return false;
    if (condition.toLowerCase().contains(query)) return true;
    final sourceName = definition.serverName;
    if (definition.source != AchievementSource.scm || sourceName == null) {
      return false;
    }
    if (sourceName.toLowerCase().contains(query)) return true;
    // A translated condition still finds the SCM source wording (review R1).
    final sourceCondition = definition.serverCondition;
    if (showCondition &&
        sourceCondition != null &&
        sourceCondition.toLowerCase().contains(query)) {
      return true;
    }
    final translated = scmAchievementTranslatedNames(
      definition.scmKey,
      sourceName,
    );
    return translated != null &&
        (translated.zhTw.toLowerCase().contains(query) ||
            translated.en.toLowerCase().contains(query));
  }

  String get unit =>
      definition.unitKey == null ? '' : strings.text(definition.unitKey!);

  /// Null while this source is unknown: neither state can be claimed.
  String? get status => !collection.isConfirmed(definition.id)
      ? null
      : strings.text(earned ? 'achievements.earned' : 'achievements.locked');
  String get memory => concealed ? '' : _memory;
  String? get signature =>
      concealed || !earned || memory.isEmpty ? null : definition.signature;
  String get _memory =>
      definition.source == AchievementSource.bridge &&
          definition.groupId == 'contract'
      ? earned
            ? collection.contractRecords[definition.id]?.localized(strings) ??
                  ''
            : ''
      : definition.serverMemory ?? strings.text(definition.memoryKey);
  int? percentageFor() =>
      definition.source != AchievementSource.bridge ||
          !collection.isConfirmed(definition.id)
      ? null
      : collection.percentages[definition.id];
  String? rarityLabelFor() {
    if (definition.source != AchievementSource.bridge ||
        !collection.isConfirmed(definition.id)) {
      return null;
    }
    final tier = collection.tiers[definition.id];
    return switch (tier) {
      'veryRare' => strings.text('achievements.appRarity.ultraRare'),
      'rare' => strings.text('achievements.appRarity.rare'),
      _ => null,
    };
  }

  String? get rarityStatusText {
    if (definition.source != AchievementSource.bridge || !collection.isReady) {
      return null;
    }
    return switch (collection.rarityState) {
      AchievementRarityState.sampleTooSmall => strings.text(
        'achievements.hallRaritySampleTooSmall',
      ),
      AchievementRarityState.unavailable => strings.text(
        'achievements.hallRarityReadFailed',
      ),
      _ => null,
    };
  }

  String? rarityTextFor() {
    final value = percentageFor();
    if (value == null) return null;
    return value < 10
        ? strings.text('achievements.appRarity.belowPointOne')
        : strings
              .text('achievements.appRarity.percentage')
              .replaceAll('{percent}', (value / 100).toStringAsFixed(1));
  }

  String? get prerequisiteHint {
    final requirements = definition.prerequisites;
    if (earned ||
        concealed ||
        !collection.isConfirmed(definition.id) ||
        requirements.every(collection.isEarned)) {
      return null;
    }
    if (definition.id == 'contract-gauntlet-graduate') {
      return strings.text('achievements.prerequisite.graduate');
    }
    if (requirements.length == 1) {
      for (final prerequisite in achievementCatalog) {
        if (prerequisite.id == requirements.single) {
          return strings
              .text('achievements.prerequisite.single')
              .replaceAll(
                '{name}',
                AchievementPresentation(prerequisite, collection, strings).name,
              );
        }
      }
    }
    return strings.text('achievements.prerequisite.multiple');
  }

  String? get note => concealed || definition.noteKey == null
      ? null
      : strings.text(definition.noteKey!);

  String? get conditionNote =>
      earned || concealed || definition.conditionNoteKey == null
      ? null
      : strings.text(definition.conditionNoteKey!);

  bool get showCondition => !earned || !definition.hideConditionWhenEarned;

  String get condition {
    if (!showCondition) return '';
    // The same words for every hidden achievement: never a clue (D1903).
    if (concealed) return strings.text('achievements.hiddenCondition');
    return definition.conditionParameters.entries.fold(
      _baseCondition,
      (text, parameter) =>
          text.replaceAll('{${parameter.key}}', parameter.value),
    );
  }

  String get _baseCondition {
    final source = definition.serverCondition;
    if (source != null) {
      return definition.source == AchievementSource.scm
          ? scmAchievementCondition(
              definition.scmKey,
              source,
              strings.locale.toLanguageTag(),
            )
          : source;
    }
    final description = definition.serverMemory;
    if (definition.source == AchievementSource.scm &&
        description != null &&
        description.isNotEmpty) {
      return description;
    }
    return strings.text(definition.conditionKey);
  }

  /// A hangar level above the next unearned one: progress belongs to the
  /// next level only, so this level shows its requirement but no count.
  bool get _laterSeriesLevel {
    final series = definition.seriesId;
    return series != null &&
        achievementCatalog.any(
          (other) =>
              other.seriesId == series &&
              other.level! < definition.level! &&
              !collection.isEarned(other.id),
        );
  }

  double? get fraction =>
      !collection.isConfirmed(definition.id) ||
          concealed ||
          _laterSeriesLevel ||
          (earned && !_showEarnedProgress) ||
          definition.ended ||
          peak == null ||
          definition.target == null ||
          definition.target! <= 0
      ? null
      : (peak! / definition.target!).clamp(0.0, 1.0);

  /// Server-confirmed stations of a journey collection, for the detail view.
  List<String> get reachedStations {
    final markers = journeyCollectionMarkers[definition.id];
    if (markers == null || !collection.isConfirmed(definition.id)) {
      return const [];
    }
    return journeyReachedStationNames(
      markers,
      collection.earnedAt.containsKey,
      locale: strings.locale,
    );
  }

  bool get inProgress => fraction != null && peak! > 0 && !earned;
  bool get nearTarget => inProgress;

  bool get _showEarnedProgress =>
      definition.usesCompletedContracts ||
      journeyCollectionMarkers.containsKey(definition.id);

  String _countText(num count, num target) {
    final text = '${achievementNumber(count)} / ${achievementNumber(target)}';
    return definition.id == 'collection-weapon-master'
        ? '${strings.text(definition.metricKey!)} $text'
        : text;
  }

  String? get progressText {
    if (!collection.isConfirmed(definition.id)) return null;
    if (concealed) return null;
    if (earned && !_showEarnedProgress) {
      return null;
    }
    if (definition.ended) return strings.text('achievements.eventEnded');
    if (_laterSeriesLevel) return null;
    // An earned journey collection without station records shows no count.
    if (journeyCollectionMarkers.containsKey(definition.id) && peak == null) {
      return null;
    }
    if (definition.target != null) {
      return peak == null
          ? (definition.seriesId == null
                ? strings.text('achievements.progressPending')
                : seriesPending)
          : _countText(peak!, definition.target!);
    }
    return null;
  }
}

/// Display precision only: confirmed progress and sorting keep original values.
/// Fractions round down to one decimal so near-complete progress never reads
/// as complete (9.96 / 10 shows 9.9, not 10).
String achievementNumber(num value) {
  // The small epsilon keeps binary fractions such as 2.3 from flooring to 2.2.
  final tenths = (value * 10 + 1e-9).floor();
  return tenths % 10 == 0
      ? (tenths ~/ 10).toString()
      : (tenths / 10).toStringAsFixed(1);
}

String achievementDate(BuildContext context, DateTime date) =>
    MaterialLocalizations.of(context).formatShortDate(date.toLocal());

/// Stable catalog order breaks ties explicitly, independently of sorting APIs.
List<AchievementDefinition> recentAchievements(
  List<AchievementDefinition> items,
  AchievementCollection collection,
) {
  final order = {for (var i = 0; i < items.length; i++) items[i].id: i};
  return [...items]..sort((a, b) {
    final dates = (collection.dateFor(b.id) ?? DateTime(0)).compareTo(
      collection.dateFor(a.id) ?? DateTime(0),
    );
    return dates != 0 ? dates : order[a.id]!.compareTo(order[b.id]!);
  });
}
