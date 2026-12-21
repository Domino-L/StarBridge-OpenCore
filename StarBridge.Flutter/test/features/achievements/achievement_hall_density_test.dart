// D722: small windows show more cards per screen; wide windows are unchanged.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_density.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';

final _catalog = futureAchievementPageCatalog(24, groupCount: 1);

Future<void> _open(WidgetTester tester, double width) async {
  sizeAchievementPageTest(tester, Size(width, 1000));
  final account = ValueNotifier(achievementTestAccount(1));
  addTearDown(account.dispose);
  await tester.pumpWidget(
    achievementPageTestApp(
      account: account,
      catalog: _catalog,
      port: PageTestRecords({
        for (final d in _catalog) d.id: DateTime.utc(2026, 12, 1),
      }),
    ),
  );
  await tester.pumpAndSettle();
}

/// Cards on the first row, and the width of one.
(int, double) _firstRow(WidgetTester tester) {
  final rects = [for (final id in hallCardIds()) tester.getRect(hallCard(id))];
  final top = rects.map((r) => r.top).reduce((a, b) => a < b ? a : b);
  final row = rects.where((r) => (r.top - top).abs() < 1).toList();
  return (row.length, row.first.width);
}

void main() {
  test('three tiers by page width', () {
    expect(AchievementHallDensity.forWidth(899), AchievementHallDensity.wide);
    expect(
      AchievementHallDensity.forWidth(900),
      AchievementHallDensity.compact,
    );
    expect(
      AchievementHallDensity.forWidth(1399),
      AchievementHallDensity.compact,
    );
    expect(
      AchievementHallDensity.forWidth(1400),
      AchievementHallDensity.medium,
    );
    expect(
      AchievementHallDensity.forWidth(1699),
      AchievementHallDensity.medium,
    );
    expect(AchievementHallDensity.forWidth(1700), AchievementHallDensity.wide);
  });

  for (final (width, columns, density) in [
    (1220.0, 6, AchievementHallDensity.compact),
    (1253.0, 6, AchievementHallDensity.compact),
    (1520.0, 6, AchievementHallDensity.medium),
    (1860.0, 7, AchievementHallDensity.wide),
  ]) {
    testWidgets('page $width: $columns cards a row', (tester) async {
      await _open(tester, width);
      final (count, cardWidth) = _firstRow(tester);
      expect(count, columns);
      expect(cardWidth, inInclusiveRange(density.minItem, density.maxItem));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a focused card keeps focus when the columns change', (
    tester,
  ) async {
    await _open(tester, 1253);
    // The seventh card: second row of six, first row of seven.
    final id = _catalog[6].id;
    final node = hallFocus(tester, hallCard(id))..requestFocus();
    await tester.pumpAndSettle();
    expect(node.hasFocus, isTrue);
    for (final width in [1860.0, 1253.0]) {
      tester.view.physicalSize = Size(width, 1000);
      await tester.pumpAndSettle();
      expect(hallFocus(tester, hallCard(id)).hasFocus, isTrue);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('small cards drop the empty rarity line, not the spoken one', (
    tester,
  ) async {
    await _open(tester, 1253);
    final strings = AppStrings.of(
      tester.element(find.byType(AchievementsPage)),
    );
    final placeholder = strings.text('achievements.hallRarityUnavailable');
    expect(find.text(placeholder), findsNothing);
    expect(
      tester.getSemantics(hallCard(hallCardIds().first)).label,
      contains(placeholder),
    );
  });

  testWidgets('wide cards keep the rarity line', (tester) async {
    await _open(tester, 1860);
    final strings = AppStrings.of(
      tester.element(find.byType(AchievementsPage)),
    );
    expect(
      find.text(strings.text('achievements.hallRarityUnavailable')),
      findsWidgets,
    );
  });
}
