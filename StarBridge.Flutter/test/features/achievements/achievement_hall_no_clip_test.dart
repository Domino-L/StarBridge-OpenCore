import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';
import 'package:starbridge_flutter/features/achievements/swift_leaderboard_page.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';

const _locales = [Locale('zh', 'CN'), Locale('zh', 'TW'), Locale('en')];

Future<void> _open(
  WidgetTester tester,
  Locale locale, {
  required Size size,
  double scale = 1,
}) async {
  sizeAchievementPageTest(tester, size);
  final account = ValueNotifier(achievementTestAccount(1));
  addTearDown(account.dispose);
  await tester.pumpWidget(
    achievementPageTestApp(
      account: account,
      catalog: achievementCatalog,
      port: PageTestRecords(const {}),
      locale: locale,
      textScale: scale,
    ),
  );
  await tester.pumpAndSettle();
}

/// A label is cut off when its box is narrower than the text needs.
void _expectWhole(WidgetTester tester, Finder label, String name) {
  expect(label, findsWidgets, reason: name);
  final paragraph = tester.renderObject<RenderParagraph>(label.first);
  final natural = TextPainter(
    text: paragraph.text,
    textDirection: TextDirection.ltr,
    textScaler: paragraph.textScaler,
  )..layout();
  expect(
    paragraph.size.width + 0.5,
    greaterThanOrEqualTo(natural.width),
    reason: '$name is cut off',
  );
  expect(paragraph.didExceedMaxLines, isFalse, reason: name);
  natural.dispose();
}

void main() {
  for (final locale in _locales) {
    for (final width in [900.0, 1280.0]) {
      testWidgets(
        'the folded sort control shows its whole label: $locale $width',
        (tester) async {
          await _open(tester, locale, size: Size(width, 900));
          final strings = AppStrings.of(
            tester.element(find.byType(AchievementsPage)),
          );
          final sort = find.byKey(const Key('achievement-hall-sort'));
          expect(sort, findsOneWidget);
          // The selected choice is "recently collected" until the user changes it.
          _expectWhole(
            tester,
            find.descendant(
              of: sort,
              matching: find.text(strings.text('achievements.recentOrder')),
            ),
            'sort label',
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'a second note line never pushes the leaderboard entry out of view',
    (tester) async {
      await _open(tester, const Locale('en'), size: const Size(1280, 700));
      final entry = find.byType(SwiftLeaderboardEntry);
      expect(entry, findsOneWidget);
      final top = tester.getTopLeft(entry).dy;
      final groups = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'achievement-hall-group-',
            ),
      );
      expect(groups, findsWidgets);
      // Picking the last category scrolls the category list, never the entry.
      final last = groups.last;
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(entry).dy, top);
      expect(top, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
    },
  );
}
