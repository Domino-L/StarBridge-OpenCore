import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_showcase.dart';

import 'package:starbridge_flutter/features/achievements/achievement_hall_object.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';
import 'scm_achievements_test.dart' as scm_fixture;

/// One owned holiday achievement with an approved condition translation.
class _ScmTitleRecords implements AchievementCollectionPort {
  const _ScmTitleRecords(this.title);
  final String title;

  @override
  Future<AchievementCollection> read({required int generation}) =>
      scm_fixture.read(
        first: {
          ...scm_fixture.page(0, total: 1),
          'items': [
            {
              ...scm_fixture.row(1, owned: true),
              'title': title,
              'type': 'HOLIDAY',
              'condition': '于圣诞节登录网站',
              'imageUrl': null,
            },
          ],
        },
      );
}

void main() {
  for (final (locale, localized, condition) in const [
    (Locale('zh', 'CN'), '星际圣诞', '于圣诞节登录'),
    (Locale('zh', 'TW'), '星際聖誕', '於聖誕節登入'),
    (Locale('en', 'US'), 'Interstellar Christmas', 'Log in on Christmas Day'),
  ]) {
    testWidgets('SCM name, detail and all search aliases in $locale', (
      tester,
    ) async {
      sizeAchievementPageTest(tester, const Size(1200, 950));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          locale: locale,
          port: PageTestRecords({}),
          scmPort: const _ScmTitleRecords('星际圣诞'),
        ),
      );
      await settleAchievementHall(tester);

      final group = find.byKey(
        const Key('achievement-hall-group-scm:scm-HOLIDAY'),
      );
      await tester.tap(group);
      await tester.pumpAndSettle();
      final entry = hallCard('scm-1');
      expect(
        find.descendant(of: entry, matching: find.text(localized)),
        findsOneWidget,
      );

      // The hall frame carries quality; conditions remain in the detail.
      expect(
        tester
            .widget<AchievementHallObject>(
              find.descendant(
                of: entry,
                matching: find.byType(AchievementHallObject),
              ),
            )
            .quality,
        AchievementQuality.gold,
      );

      final search = find.byKey(const Key('achievement-hall-search'));
      await tester.enterText(search, 'no matching achievement');
      await tester.pumpAndSettle();
      expect(entry, findsNothing);
      // Titles in all three languages and the SCM source condition (review R1).
      for (final query in [
        '星际圣诞',
        '星際聖誕',
        'INTERSTELLAR CHRISTMAS',
        '于圣诞节登录',
      ]) {
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: entry, matching: find.text(localized)),
          findsOneWidget,
          reason: query,
        );
      }

      await tester.tap(entry);
      await tester.pumpAndSettle();
      final detail = find.byKey(const Key('achievement-detail'));
      expect(
        find.descendant(of: detail, matching: find.text(localized)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: detail, matching: find.text(condition)),
        findsOneWidget,
      );
      expect(find.text('Original SCM description'), findsWidgets);
    });
  }

  testWidgets('SCM name is localized in the profile showcase', (tester) async {
    const locale = Locale('en', 'US');
    final collection = await const _ScmTitleRecords('星际圣诞').read(generation: 1);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: const [AppStringsDelegate()],
        supportedLocales: AppStrings.supportedLocales,
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          locale,
        ),
        home: Scaffold(
          body: ProfileAchievementShowcase(
            items: profileOwnerAchievements(collection, const ['scm-1']),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final hero = find.byKey(const Key('profile-achievement-hero'));
    expect(
      find.descendant(of: hero, matching: find.text('Interstellar Christmas')),
      findsOneWidget,
    );
  });
}
