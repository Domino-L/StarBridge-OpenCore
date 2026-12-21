import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_field.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_order_control.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';

final _catalog = [
  achievementCatalog.firstWhere((d) => d.id == 'first-entry'),
  achievementCatalog.firstWhere((d) => d.id == 'contract-first'),
  achievementCatalog.firstWhere((d) => d.id == 'hangar-home-1'),
];
final _awards = {
  'first-entry': DateTime.utc(2026, 11, 1),
  'contract-first': DateTime.utc(2026, 11, 2),
};

Future<void> _open(
  WidgetTester tester,
  double width,
  InteractionSuite suite,
) async {
  sizeAchievementPageTest(tester, Size(width, 1100));
  final account = ValueNotifier(achievementTestAccount(1));
  addTearDown(account.dispose);
  final fixture = achievementPageTestApp(
    account: account,
    catalog: _catalog,
    port: PageTestRecords(_awards),
  ) as RepaintBoundary;
  final app = fixture.child! as MaterialApp;
  await tester.pumpWidget(
    MaterialApp(
      locale: app.locale,
      supportedLocales: app.supportedLocales,
      localizationsDelegates: app.localizationsDelegates,
      theme: app.theme,
      builder: (context, child) => app.builder!(
        context,
        StarBridgeInteractionConfiguration(suite: suite, child: child!),
      ),
      home: app.home,
    ),
  );
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, String key) {
  final text = tester.widget<Text>(find.byKey(Key(key)));
  return text.data ?? text.textSpan!.toPlainText();
}

void _totals(
  WidgetTester tester,
  List<AchievementDefinition> shown, {
  required int percent,
}) {
  final strings = AppStrings.of(tester.element(find.byType(AchievementsPage)));
  final owned = shown.where((d) => _awards.containsKey(d.id));
  expect(
    _text(tester, 'achievement-summary'),
    strings
        .text('achievements.summary')
        .replaceAll('{earned}', '${owned.length}')
        .replaceAll('{total}', '${shown.length} · $percent%'),
  );
  expect(
    _text(tester, 'achievement-total-points'),
    strings
        .text('achievements.points.group')
        .replaceAll(
          '{earned}',
          '${owned.fold(0, (n, d) => n + achievementEarnedPoints(d, earned: true))}',
        )
        .replaceAll(
          '{total}',
          '${shown.fold(0, (n, d) => n + achievementTotalPoints(d))}',
        ),
  );
}

void main() {
  testWidgets(
    'category totals count and points; search shows all category totals',
    (tester) async {
      await _open(tester, 1600, InteractionSuite.standard);
      _totals(tester, _catalog, percent: 66);
      await tester.tap(
        find.byKey(const Key('achievement-hall-group-bridge:contract')),
      );
      await tester.pumpAndSettle();
      _totals(tester, [_catalog[1]], percent: 100);
      await chooseHallOption(tester, 'achievement-hall-filter', '尚未收藏');
      _totals(tester, [_catalog[1]], percent: 100);
      await chooseHallOption(tester, 'achievement-hall-filter', '全部');
      await tester.enterText(
        find.byKey(const Key('achievement-hall-search')),
        '初入星海',
      );
      await tester.pumpAndSettle();
      expect(hallCardIds(), ['first-entry']);
      _totals(tester, _catalog, percent: 66);
      await tester.tap(
        find.byKey(const Key('achievement-hall-group-bridge:hangar')),
      );
      await tester.pumpAndSettle();
      _totals(tester, [_catalog[2]], percent: 0);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('achievement-hall-search')))
            .controller!
            .text,
        isEmpty,
      );
      expect(find.byKey(const Key('achievement-page-tabs')), findsNothing);
      expect(find.text('列表'), findsNothing);
      expect(find.text('展厅'), findsNothing);
      expect(find.text('成就中心'), findsNothing);
      expect(find.text('收藏你的星海旅程'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cards say collected or not, quality and points', (tester) async {
    await _open(tester, 1600, InteractionSuite.standard);
    final strings = AppStrings.of(
      tester.element(find.byType(AchievementsPage)),
    );
    for (final (id, state) in [
      ('first-entry', 'achievements.earned'),
      ('hangar-home-1', 'achievements.locked'),
    ]) {
      final label = tester.getSemantics(hallCard(id)).label;
      expect(label, contains(strings.text(state)));
      expect(
        label,
        contains(
          '${achievementQualityPoints(achievementQuality(_catalog.firstWhere((d) => d.id == id)))}',
        ),
      );
    }
  });

  testWidgets('only the cards in view are built; scrolling reaches the rest', (
    tester,
  ) async {
    final large = List.generate(
      300,
      (i) => AchievementDefinition(
        id: 'synthetic-$i',
        nameKey: achievementCatalog.first.nameKey,
        conditionKey: achievementCatalog.first.conditionKey,
        memoryKey: achievementCatalog.first.memoryKey,
        earnedAsset: achievementCatalog.first.earnedAsset,
        lockedAsset: achievementCatalog.first.lockedAsset,
      ),
    );
    sizeAchievementPageTest(tester, const Size(1200, 820));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        catalog: large,
        port: PageTestRecords({}),
      ),
    );
    await tester.pumpAndSettle();
    expect(hallCardIds().length, lessThan(40));
    expect(hallCardIds(), contains('synthetic-0'));
    expect(hallCardIds(), isNot(contains('synthetic-299')));
    expect(
      tester.getSemantics(hallCard('synthetic-0')).label,
      contains(
        AppStrings.of(tester.element(find.byType(AchievementsPage)))
            .text('achievements.locked'),
      ),
    );
    await tester.scrollUntilVisible(
      hallCard('synthetic-299'),
      600,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 200,
    );
    await tester.pumpAndSettle();
    expect(hallCardIds().length, lessThan(40));
    expect(tester.getSemantics(hallCard('synthetic-299')).label, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final earned in [false, true]) {
    testWidgets('wide category switches reset lazy rows (earned: $earned)', (
      tester,
    ) async {
      sizeAchievementPageTest(tester, const Size(1200, 820));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      final catalog = futureAchievementPageCatalog(300, groupCount: 2);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          catalog: catalog,
          port: PageTestRecords({
            if (earned)
              for (final d in catalog) d.id: DateTime.utc(2026, 12, 1),
          }),
        ),
      );
      await tester.pumpAndSettle();
      await chooseHallOption(tester, 'achievement-hall-sort', '目录顺序');
      await tester.tap(
        find.byKey(const Key('achievement-hall-group-bridge:g0')),
      );
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      final scrollable = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final (last, next, first) in [
        ('future-298', 'g1', 'future-1'),
        ('future-299', 'g0', 'future-0'),
      ]) {
        await tester.scrollUntilVisible(
          hallCard(last),
          600,
          scrollable: scrollable,
          maxScrolls: 200,
        );
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(1000));
        await tester.tap(
          find.byKey(Key('achievement-hall-group-bridge:$next')),
        );
        await tester.pumpAndSettle();
        expect(scroll.offset, 0);
        expect(hallCard(first).hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('only the focused row survives scrolling out of the cache', (
    tester,
  ) async {
    sizeAchievementPageTest(tester, const Size(1200, 820));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        catalog: futureAchievementPageCatalog(300, groupCount: 1),
        port: PageTestRecords({}),
      ),
    );
    await tester.pumpAndSettle();
    final card = hallCard('future-0');
    final node = hallFocus(tester, card);
    node.requestFocus();
    await tester.pumpAndSettle();
    expect(node.hasFocus, isTrue);
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    scroll.jumpTo(8000);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(5000));
    // A kept-alive row is off stage: still in the tree, not painted.
    final kept = find.byWidgetPredicate(
      (w) =>
          w.key == const Key('achievement-hall-locked-item-future-0') ||
          w.key == const Key('achievement-hall-item-future-0'),
      skipOffstage: false,
    );
    expect(kept, findsOneWidget);
    expect(node.context, isNotNull);
    expect(node.hasFocus, isTrue);
    expect(hallCardIds().length, lessThan(40));
    node.unfocus();
    await tester.pumpAndSettle();
    scroll.jumpTo(scroll.offset + 600);
    await tester.pumpAndSettle();
    expect(kept, findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final suite in InteractionSuite.values) {
    testWidgets('$suite keyboard focus survives the drop-down breakpoint', (
      tester,
    ) async {
      await _open(tester, 1600, suite);
      final order = find.byKey(const Key('achievement-hall-sort'));
      bool focusInOrder() {
        final context = FocusManager.instance.primaryFocus?.context;
        if (context == null) return false;
        final control = find
            .ancestor(
              of: order,
              matching: find.byWidgetPredicate(
                (w) => w is AchievementOrderControl,
              ),
            )
            .evaluate()
            .single;
        var inside = false;
        context.visitAncestorElements((e) {
          inside = identical(e, control);
          return !inside;
        });
        return inside;
      }

      for (var i = 0; i < 40 && !focusInOrder(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focusInOrder(), isTrue);
      for (final width in [420.0, 1600.0]) {
        tester.view.physicalSize =
            Size(width, 1100) * tester.view.devicePixelRatio;
        await tester.pumpAndSettle();
        expect(focusInOrder(), isTrue, reason: 'at $width');
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final suite in InteractionSuite.values) {
    testWidgets(
      '$suite narrow filter and order dropdowns still select without checkmarks',
      (tester) async {
        await _open(tester, 420, suite);
        expect(find.byType(StarBridgeSelectField<String>), findsOneWidget);
        expect(
          find.byWidgetPredicate((w) => w is StarBridgeSelectField),
          findsNWidgets(2),
        );
        for (final id in ['achievement-hall-filter', 'achievement-hall-sort']) {
          await tester.tap(find.byKey(Key(id)));
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.check), findsNothing);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
        expect(hallCardIds(), [
          'contract-first',
          'first-entry',
          'hangar-home-1',
        ]);
        await chooseHallOption(tester, 'achievement-hall-filter', '尚未收藏');
        expect(hallCardIds(), ['hangar-home-1']);
        await chooseHallOption(tester, 'achievement-hall-filter', '已收藏');
        expect(hallCardIds(), ['contract-first', 'first-entry']);
        await chooseHallOption(tester, 'achievement-hall-sort', '目录顺序');
        expect(hallCardIds(), ['first-entry', 'contract-first']);
        await chooseHallOption(tester, 'achievement-hall-sort', '最近获得');
        expect(hallCardIds(), ['contract-first', 'first-entry']);
        expect(find.byIcon(Icons.check), findsNothing);
        final semantics = tester.ensureSemantics();
        final category = find.byKey(
          const Key('achievement-hall-group-bridge:contract'),
        );
        await tester.ensureVisible(category);
        await tester.tap(category);
        await tester.pumpAndSettle();
        expect(tester.getSemantics(category), isSemantics(isSelected: true));
        expect(find.byIcon(Icons.check), findsNothing);
        semantics.dispose();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
