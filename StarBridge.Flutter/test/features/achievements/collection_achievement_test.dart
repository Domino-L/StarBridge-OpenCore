import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';

void main() {
  final cards = achievementCatalog.where((d) => d.groupId == 'collection');
  final pearl = cards.first;
  final guns = cards.singleWhere((d) => d.id == 'collection-weapon-master');
  test('collection catalog and pending art', () {
    expect(cards.map((d) => d.id), [
      'collection-irradiated-pearl',
      'collection-weapon-master',
      'collection-dog-handler',
      'collection-worm-slayer',
      'collection-hunter',
      'collection-zoologist',
      'collection-wild-gifts',
      'collection-home-grown',
      'collection-mind-mushrooms',
      'collection-botanist',
      'collection-rock-breaker',
      'collection-more-power',
      'collection-orbital-laser',
      'collection-geologist',
    ]);
    expect(achievementQuality(pearl), AchievementQuality.cyan);
    expect(achievementQuality(guns), AchievementQuality.red);
    expect(achievementTotalPoints(guns), 3000);
    final hela = cards.skip(2);
    expect(hela.map((d) => d.signature).toSet(), {'海拉'});
    // D1623/D1626: these two stay concealed until earned.
    expect(hela.where((d) => d.hidden).map((d) => d.id), [
      'collection-mind-mushrooms',
      'collection-botanist',
    ]);
    expect(hela.map(achievementTotalPoints), [
      ...[250, 250, 250, 600],
      ...[250, 250, 250, 600],
      ...[600, 600, 600, 1500],
    ]);
    expect(pearl.target, isNull);
    expect(guns.hidden, isFalse);
    expect(guns.target, 48);
    for (final d in cards) {
      for (final earned in [false, true]) {
        for (final size in [192, 512]) {
          final state = earned ? 'earned' : 'locked';
          expect(
            d.artAsset(
              earned: earned,
              logicalSize: size.toDouble(),
              devicePixelRatio: 1,
            ),
            'assets/achievements/${d.id}-$state-$size.webp',
          );
        }
      }
    }
  });

  for (final (locale, group, hint, name, condition, memory, master, progress)
      in [
        (
          const Locale('zh', 'CN'),
          '收集',
          '好像忘记了什么……',
          '这玩意怎么发绿光',
          '拿起一颗辐射沙虫珍珠',
          '好消息：它在发光，坏消息：它不发热',
          '武器大师',
          '已拿过 17 / 48',
        ),
        (
          const Locale('zh', 'TW'),
          '收集',
          '好像忘記了什麼……',
          '這玩意怎麼發綠光',
          '拿起一顆輻射沙蟲珍珠',
          '好消息：它在發光，壞消息：它不發熱',
          '武器大師',
          '已拿過 17 / 48',
        ),
        (
          const Locale('en', 'US'),
          'Collection',
          "Something's slipping your mind…",
          'Why Is This Glowing?',
          'Pick up an irradiated sandworm pearl',
          'Good news: it glows. Bad news: no heat.',
          'Weapon Master',
          'Picked up 17 / 48',
        ),
      ]) {
    test('$locale hidden text and server progress', () {
      final strings = AppStrings.resolve(locale);
      expect(strings.text(pearl.groupNameKey), group);
      for (final earned in [false, true]) {
        final snapshot = AchievementCollection(
          generation: 1,
          status: AchievementCollectionStatus.ready,
          earnedAt: {if (earned) pearl.id: DateTime.utc(2026)},
          progress: {guns.id: 17},
        );
        final p = AchievementPresentation(pearl, snapshot, strings);
        expect(p.concealed, !earned);
        expect(p.name, earned ? name : strings.text('achievements.hidden'));
        expect(p.condition, earned ? condition : hint);
        expect(p.memory, earned ? memory : '');
        expect(p.signature, earned ? '海拉' : isNull);
        expect(p.progressText, isNull);
        expect(p.matchesSearch(name.toLowerCase()), earned);
        final g = AchievementPresentation(guns, snapshot, strings);
        expect(g.name, master);
        expect(g.progressText, progress);
        expect(g.earned, isFalse);
      }
    });
  }
}
