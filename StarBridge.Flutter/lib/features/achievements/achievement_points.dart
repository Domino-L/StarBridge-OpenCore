import '../../app/localization/app_strings.dart';
import 'achievement_catalog.dart';
import 'scm_achievement_key.dart';

// D180/D207: every card and group header writes out the citizen points an
// achievement gives. Quality is ours (D146 甲): difficulty and meaning, never
// SCM rarity or the share of players. Points follow the HK points catalog
// (points-catalog.json `quality`: steel 250, cyan 600, gold 1500, red 3000).

enum AchievementQuality { steel, cyan, gold, red }

const _s = AchievementQuality.steel, _c = AchievementQuality.cyan;
const _g = AchievementQuality.gold, _r = AchievementQuality.red;

const _ownQuality = <String, AchievementQuality>{
  'first-entry': _s,
  'journey-fatal-collision': _s,
  'journey-narrow-escape': _r,
  'journey-last-drink': _s,
  'collection-irradiated-pearl': _c,
  'collection-weapon-master': _r,
  'collection-dog-handler': _s,
  'collection-wild-gifts': _s,
  'collection-orbital-laser': _c,
  'collection-worm-slayer': _s,
  'collection-hunter': _s,
  'collection-zoologist': _c,
  'collection-home-grown': _s,
  'collection-mind-mushrooms': _s,
  'collection-botanist': _c,
  'collection-rock-breaker': _c,
  'collection-more-power': _c,
  'collection-geologist': _g,
  'journey-first-death': _s,
  'partners-man': _s,
  'partners-legend-captain': _s,
  'partners-medic': _c,
  'partners-revived': _c,
  'journey-lorville': _s,
  'journey-area18': _s,
  'journey-orison': _s,
  'journey-new-babbage': _s,
  'journey-stanton': _c,
  'journey-grimhex': _s,
  'journey-levski': _c,
  'journey-pyro-majors': _c,
  'journey-pyro-all': _g,
  'contract-first': _s,
  'contract-total-10': _s,
  'contract-total-50': _c,
  'contract-total-100': _g,
  'contract-total-500': _g,
  'contract-tsg-complete': _c,
  'contract-tsg-lead': _c,
  'contract-tsg-swift': _g,
  'contract-tsg-deathless': _g,
  'contract-tsg-veteran': _g,
  'contract-hyperion-open': _c,
  'contract-hyperion-lead': _c,
  'contract-hyperion-deathless': _g,
  'contract-hyperion-swift': _g,
  'contract-hyperion-veteran': _g,
  'contract-orison-complete': _c,
  'contract-orison-deathless': _g,
  'contract-orison-swift': _g,
  'contract-orison-veteran': _g,
  'contract-gauntlet-1': _s,
  'contract-gauntlet-2': _s,
  'contract-gauntlet-3': _s,
  'contract-gauntlet-4': _s,
  'contract-gauntlet-5': _c,
  'contract-gauntlet-6': _c,
  'contract-gauntlet-7': _g,
  'contract-gauntlet-8': _g,
  'contract-gauntlet-graduate': _g,
};

/// Hangar series, levels I–V.
const _seriesQuality = <String, List<AchievementQuality>>{
  'hangar-home': [_s, _s, _c, _c, _g],
  'hangar-collection': [_s, _s, _c, _c, _g],
  'hangar-paths': [_s, _s, _c, _c, _g],
};

/// SCM titles grouped by the Hong Kong points catalog.
const _scmQuality = <String, Map<String, AchievementQuality>>{
  'HOLIDAY': {
    '新春快乐': _g,
    '辞旧迎新': _g,
    '花灯初上': _g,
    '粽情端午': _g,
    '鹊桥相会': _g,
    '月圆人团圆': _g,
    '腊八寒冬': _g,
    '新年新气象': _g,
    '星际有情人': _g,
    '星际整蛊师': _g,
    '星际劳模': _g,
    '童心未泯': _g,
    '星际鬼才': _g,
    '星际圣诞': _g,
    '登高望远': _g,
    '国庆节': _g,
  },
  'EVENT_LIMITED': {'春节欢庆': _s, '春节精英': _c, '签到达人': _c},
  'NORMAL|SPECIAL': {
    '萌新启航': _s,
    '中登': _c,
    '纵横星海': _g,
    '攻略新手': _s,
    '攻略达人': _c,
    '攻略大师': _g,
    '初涉商海': _s,
    '商业精英': _c,
    '商业大亨': _g,
    '猎头帮': _s,
    '猎头帮首脑': _c,
  },
  'HIDDEN': {},
};

({String? group, AchievementQuality quality}) matchScmAchievementQuality(
  ScmAchievementKey key,
) {
  for (final candidate in scmAchievementCandidates(key)) {
    final quality = _scmQuality[candidate.group]?[candidate.title];
    if (quality != null) return (group: candidate.group, quality: quality);
  }
  return (group: null, quality: _s);
}

AchievementQuality achievementQuality(AchievementDefinition d) {
  final quality = d.serverQuality?.trim().toLowerCase();
  if (quality != null && quality.isNotEmpty) {
    return AchievementQuality.values.firstWhere(
      (tier) => tier.name == quality,
      orElse: () => AchievementQuality.gold,
    );
  }
  if (d.source == AchievementSource.scm) {
    final key = d.scmKey;
    return key == null ? _s : matchScmAchievementQuality(key).quality;
  }
  final series = _seriesQuality[d.seriesId];
  if (series != null) return series[d.level! - 1];
  return _ownQuality[d.id] ?? _s;
}

int achievementQualityPoints(AchievementQuality q) => switch (q) {
  AchievementQuality.steel => 250,
  AchievementQuality.cyan => 600,
  AchievementQuality.gold => 1500,
  AchievementQuality.red => 3000,
};

String achievementQualityLabel(AppStrings s, AchievementQuality q) =>
    s.text('achievements.points.quality.${q.name}');

int achievementTotalPoints(AchievementDefinition d) =>
    achievementQualityPoints(achievementQuality(d));

int achievementEarnedPoints(AchievementDefinition d, {required bool earned}) =>
    earned ? achievementTotalPoints(d) : 0;
