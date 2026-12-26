import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_completion.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_showcase.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';

import 'achievement_collection_controller_test.dart' show achievementTestAccount;
import 'achievement_page_test_support.dart';
import 'scm_achievements_test.dart' as scm;

void main() {
  const id = 'journey-fatal-collision';
  final crash = achievementCatalog.singleWhere((d) => d.id == id);
  final date = DateTime.utc(2026, 12, 17);
  final chinese = AppStrings.resolve(const Locale('zh', 'CN'));

  test('two-player cards stay out of the catalog, even once earned', () {
    expect(achievementCatalog.where((d) => d.id.startsWith('partners-')), isEmpty);
    // A test account may already hold one: the visitor's showcase skips it.
    final shown = profileVisitorAchievements([
      PersonalProfilePublicAchievement('partners-man', date),
      PersonalProfilePublicAchievement(id, date),
    ]);
    expect(shown.map((item) => item.definition.id), [id]);
  });

  const deathId = 'journey-first-death';
  final death = achievementCatalog.singleWhere((d) => d.id == deathId);
  test('First death is a hidden steel adventure', () {
    expect(death.groupId, 'adventures');
    expect(achievementEarnedPoints(death, earned: false), 0);
    expect(achievementEarnedPoints(death, earned: true), 250);
    expect(death.hidden, isTrue);
    expect(death.hideConditionWhenEarned, isTrue);
    expect(achievementQuality(death), AchievementQuality.steel);
    for (final earned in [false, true]) {
      for (final size in [192, 512]) {
        final state = earned ? 'earned' : 'locked';
        expect(
          death.artAsset(
            earned: earned,
            logicalSize: size.toDouble(),
            devicePixelRatio: 1,
          ),
          'assets/achievements/$deathId-$state-$size.webp',
        );
      }
    }
  });

  for (final (locale, name, condition, memory) in [
    (const Locale('zh', 'CN'), '欢迎来到星际公民', '第一次死亡', '谁还没有个第一次呢？'),
    (const Locale('zh', 'TW'), '歡迎來到星際公民', '第一次死亡', '誰還沒有個第一次呢？'),
    (const Locale('en', 'US'), 'Welcome to Star Citizen', 'Die for the first time',
      'Everyone has a first time.'),
  ]) {
    test('$locale death condition stays private even after unlock', () {
      final strings = AppStrings.resolve(locale);
      expect(strings.text(death.conditionKey), condition);
      for (final earned in [false, true]) {
        final collection = AchievementCollection(
          generation: 1,
          status: AchievementCollectionStatus.ready,
          earnedAt: {if (earned) deathId: date},
        );
        final p = AchievementPresentation(death, collection, strings);
        expect(p.name, earned ? name : strings.text('achievements.hidden'));
        expect(p.signature, earned ? '千禧' : isNull);
        expect(p.memory, earned ? memory : '');
        expect(p.condition, earned ? '' : strings.text('achievements.hiddenCondition'));
        expect(p.matchesSearch(condition.toLowerCase()), isFalse);
        expect(p.matchesSearch(name.toLowerCase()), earned);
      }
    });
  }

  for (final earned in [false, true]) {
    testWidgets('first death detail signature earned=$earned', (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 900));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          catalog: [death],
          port: PageTestRecords({if (earned) deathId: date}),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('第一次死亡'), findsNothing);
      if (!earned) expect(find.textContaining('千禧'), findsNothing);
      await tester.tap(hallCard(deathId));
      await tester.pumpAndSettle();
      expect(find.byType(AchievementDetail), findsOneWidget);
      expect(find.textContaining('第一次死亡'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AchievementDetail),
          matching: find.text('—— 千禧'),
        ),
        earned ? findsOneWidget : findsNothing,
      );
      if (!earned) expect(find.textContaining('千禧'), findsNothing);
    });
  }

  const lastDrinkId = 'journey-last-drink';
  final lastDrink = achievementCatalog.singleWhere((d) => d.id == lastDrinkId);
  test('One for the Road is a hidden steel adventure', () {
    expect(lastDrink.groupId, 'adventures');
    expect(lastDrink.hidden, isTrue);
    expect(achievementQuality(lastDrink), AchievementQuality.steel);
    expect(achievementEarnedPoints(lastDrink, earned: true), 250);
    expect(chinese.text(lastDrink.nameKey), '最后一杯');
    expect(
      AppStrings.resolve(const Locale('en', 'US')).text(lastDrink.nameKey),
      'One for the Road',
    );
  });

  const escapeId = 'journey-narrow-escape';
  final escape = achievementCatalog.singleWhere((d) => d.id == escapeId);
  test('Narrow Escape is a hidden quantum-tier adventure', () {
    expect(escape.groupId, 'adventures');
    expect(escape.hidden, isTrue);
    expect(escape.hideConditionWhenEarned, isTrue);
    expect(achievementQuality(escape), AchievementQuality.red);
    for (final earned in [false, true]) {
      for (final size in [192, 512]) {
        final state = earned ? 'earned' : 'locked';
        expect(
          escape.artAsset(
            earned: earned,
            logicalSize: size.toDouble(),
            devicePixelRatio: 1,
          ),
          'assets/achievements/$escapeId-$state-$size.webp',
        );
      }
    }
  });

  for (final (locale, name, condition, memory) in [
    (const Locale('zh', 'CN'), '死里逃生', '某次极其惊险的脱身', '还能看见星星，真好。'),
    (const Locale('zh', 'TW'), '死裡逃生', '某次極其驚險的脫身', '還能看見星星，真好。'),
    (const Locale('en', 'US'), 'Narrow Escape', 'A particularly close call',
      'Good to see the stars again.'),
  ]) {
    test('$locale escape condition stays private even after unlock', () {
      final strings = AppStrings.resolve(locale);
      expect(strings.text(escape.conditionKey), condition);
      for (final earned in [false, true]) {
        final collection = AchievementCollection(
          generation: 1,
          status: AchievementCollectionStatus.ready,
          earnedAt: {if (earned) escapeId: date},
        );
        final p = AchievementPresentation(escape, collection, strings);
        expect(p.name, earned ? name : strings.text('achievements.hidden'));
        expect(p.memory, earned ? memory : '');
        expect(p.condition, earned ? '' : strings.text('achievements.hiddenCondition'));
        expect(p.matchesSearch(condition.toLowerCase()), isFalse);
        expect(p.matchesSearch(name.toLowerCase()), earned);
      }
    });
  }

  test('single 250-point adventure is independent of the journey reward', () {
    expect(crash.groupId, 'adventures');
    expect(crash.target, isNull);
    expect(crash.seriesId, isNull);
    expect(achievementQuality(crash), AchievementQuality.steel);
    expect(achievementEarnedPoints(crash, earned: false), 0);
    expect(achievementEarnedPoints(crash, earned: true), 250);
    final journey = achievementCatalog.where((d) => d.groupId == 'journey');
    final collection = AchievementCollection(
      generation: 1,
      status: AchievementCollectionStatus.ready,
      earnedAt: {for (final d in journey) d.id: date},
    );
    expect(journeyHallComplete([
      for (final d in journey) AchievementPresentation(d, collection, chinese),
    ]), isTrue);
    for (final earned in [true, false]) {
      for (final size in [192, 512]) {
        final state = earned ? 'earned' : 'locked';
        expect(
          crash.artAsset(
            earned: earned,
            logicalSize: size.toDouble(),
            devicePixelRatio: 1,
          ),
          'assets/achievements/$id-$state-$size.webp',
        );
      }
    }
  });

  for (final (locale, group, hint, name, condition, memory) in [
    (const Locale('zh', 'CN'), '历险', '好像忘记了什么……', '斯坦顿交通委提醒您',
      '亲自驾驶时发生一次致命撞击', '行船不规范，保险两行泪'),
    (const Locale('zh', 'TW'), '歷險', '好像忘記了什麼……', '斯坦頓交通委提醒您',
      '親自駕駛時發生一次致命撞擊', '行船不規範，保險兩行淚'),
    (const Locale('en', 'US'), 'Adventures', "Something's slipping your mind…",
      'Stanton Transit Reminds You',
      "Have a fatal crash while you're at the controls",
      'Fly sloppy, and insurance weeps.'),
  ]) {
    test('$locale search only matches disclosed text', () {
      final strings = AppStrings.resolve(locale);
      expect(strings.text(crash.groupNameKey), group);
      expect(strings.text(crash.conditionKey), condition);
      for (final earned in [false, true]) {
        final p = AchievementPresentation(
          crash,
          AchievementCollection(
            generation: 1,
            status: AchievementCollectionStatus.ready,
            earnedAt: {if (earned) id: date},
          ),
          strings,
        );
        expect(p.name, earned ? name : strings.text('achievements.hidden'));
        expect(p.condition, earned ? '' : hint);
        expect(p.memory, earned ? memory : '');
        expect(p.signature, earned ? 'S.G.Winterlight' : isNull);
        expect(p.progressText, isNull);
        expect(p.matchesSearch(name.toLowerCase()), earned);
        expect(p.matchesSearch(condition.toLowerCase()), isFalse);
      }
    });
  }

  test('locked SCM hidden rows also conceal original server text', () async {
    final collection = await scm.read(first: {
      ...scm.page(0, total: 1),
      'items': [
        {...scm.row(1), 'type': 'HIDDEN'},
      ],
    });
    final p = AchievementPresentation(collection.catalog.single, collection, chinese);
    expect(p.name, '隐藏成就');
    expect(p.condition, '好像忘记了什么……');
    expect(p.matchesSearch('title'), isFalse);
    expect(p.matchesSearch('original'), isFalse);
  });

  for (final earned in [false, true]) {
    testWidgets('hall, semantics and detail earned=$earned', (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 900));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          catalog: [crash],
          port: PageTestRecords({if (earned) id: date}),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      final tile = hallCard(id);
      final image = tester.widget<Image>(
        find.descendant(of: tile, matching: find.byType(Image)),
      );
      expect((image.image as AssetImage).assetName,
          contains(earned ? '-earned-' : '-locked-'));
      expect(image.excludeFromSemantics, isTrue);
      expect(find.byType(AchievementArt), findsWidgets);
      void checkVisibility() {
        expect(find.textContaining('致命撞击'), findsNothing);
        expect(find.bySemanticsLabel(RegExp('致命撞击')), findsNothing);
        if (!earned) {
          expect(find.textContaining('斯坦顿交通委'), findsNothing);
          expect(find.textContaining('Winterlight'), findsNothing);
          expect(
            find.bySemanticsLabel(RegExp('斯坦顿交通委|行船不规范|Winterlight')),
            findsNothing,
          );
          expect(find.bySemanticsLabel(RegExp('好像忘记了什么')), findsWidgets);
        }
      }
      if (!earned) expect(find.text('—'), findsNothing);
      checkVisibility();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      checkVisibility();
      Finder detail(String text) => find.descendant(
        of: find.byType(AchievementDetail),
        matching: find.text(text),
      );
      expect(detail(earned ? '斯坦顿交通委提醒您' : '隐藏成就'), findsOneWidget);
      expect(
        detail(earned ? '行船不规范，保险两行泪' : '好像忘记了什么……'),
        findsOneWidget,
      );
      expect(
        detail('—— S.G.Winterlight'),
        earned ? findsOneWidget : findsNothing,
      );
      expect(detail('达成条件'), earned ? findsNothing : findsOneWidget);
      semantics.dispose();
    });
  }
}
