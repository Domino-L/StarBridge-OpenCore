import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter/material.dart';

import '../../support/text_fit_assertions.dart';

import 'package:starbridge_flutter/features/achievements/achievement_hall_locked_item.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/points_coin_mark.dart';
import 'package:starbridge_flutter/design_system/styles/achievement_hall_palette.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_object.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_view.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_density.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_scene_card.dart';

import 'package:starbridge_flutter/features/achievements/scm_achievement_wire.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';

import 'achievement_hall_test_helpers.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;

class _HallCollection implements AchievementCollectionPort {
  const _HallCollection({
    this.complete = false,
    this.rarityState,
    this.ownedIds = const {},
    this.percentages = const {},
  });

  final bool complete;
  final AchievementRarityState? rarityState;
  final Set<String> ownedIds;
  final Map<String, int> percentages;

  @override
  Future<AchievementCollection> read({required int generation}) async =>
      AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.ready,
        rarityState: rarityState,
        ownedIds: ownedIds,
        percentages: percentages,
        earnedAt: {
          'journey-pyro-all': DateTime.utc(2026, 11, 21),
          if (complete)
            for (final definition in achievementCatalog)
              if (definition.groupId == 'journey')
                definition.id: DateTime.utc(2026, 11, 21),
        },
        progress: const {'journey-stanton': 3},
      );
}

class _SpecialHallCollection implements AchievementCollectionPort {
  const _SpecialHallCollection({this.type = 'SPECIAL'});

  /// SCM type; "签到达人" is EVENT_LIMITED in SCM, which the name lookup
  /// groups by (same rule as HK points).
  final String type;

  @override
  Future<AchievementCollection> read({required int generation}) =>
      readScmAchievementPages(
        {
          'schemaVersion': 1,
          'snapshotId': 'test',
          'total': 1,
          'offset': 0,
          'readAtUtc': '2026-11-24T00:00:00Z',
          'cachedAtUtc': null,
          'nextOffset': null,
          'items': [
            {
              'id': 'scm-1',
              'name': 'scm_1',
              'title': '签到达人',
              'description': '签到达人',
              'condition': '签到',
              'imageUrl': null,
              'rarity': 'RARE',
              'type': type,
              'unlocked': false,
              'unlockedAtUtc': null,
              'currentValue': 0,
              'targetValue': 1,
            },
          ],
        },
        (_, _) async => throw StateError('Unexpected second page'),
        generation: generation,
        cached: false,
      );
}

Future<ValueNotifier<AccountProjection>> _openPage(
  WidgetTester tester, {
  double width = 1440,
  Locale locale = const Locale('zh', 'CN'),
  AchievementCollectionPort? scmPort,
  AchievementCollectionPort port = const _HallCollection(),
  Future<int?> Function(String)? readMilestone,
  Widget? floatingActionButton,
}) async {
  final account = ValueNotifier(achievementTestAccount(1));
  addTearDown(account.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1000);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final page = AchievementsPage(account: account, port: port, scmPort: scmPort);
  Widget home = Scaffold(
    body: page,
    floatingActionButton: floatingActionButton,
  );
  if (readMilestone != null) {
    final focus = PointsShopFocus();
    final balance = _HallBalance();
    addTearDown(focus.dispose);
    addTearDown(balance.state.dispose);
    home = PointsScope(
      balance: balance,
      focus: focus,
      readMilestone: readMilestone,
      child: home,
    );
  }
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
  return account;
}

class _HallBalance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state =
      ValueNotifier<PointsBalanceState>(const PointsBalanceKnown(0));
}

Future<void> _chooseJourney(WidgetTester tester) async {
  await tester.tap(
    find.byKey(const Key('achievement-hall-group-bridge:journey')),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final long in [true, false]) {
    testWidgets('未解锁成就条件正文 long=$long', (tester) async {
      final body = long ? textFitLongBody : textFitShortBody;
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final base = achievementCatalog.first;
      final definition = AchievementDefinition(
        id: 'text-fit',
        nameKey: base.nameKey,
        conditionKey: base.conditionKey,
        memoryKey: base.memoryKey,
        earnedAsset: base.earnedAsset,
        lockedAsset: base.lockedAsset,
        serverCondition: body,
      );
      final collection = AchievementCollection(
        generation: 1,
        status: AchievementCollectionStatus.ready,
      );
      var inspected = 0;
      await tester.pumpWidget(
        textFitApp(
          SingleChildScrollView(
            child: SizedBox(
              width: 300,
              child: Builder(
                builder: (context) => AchievementHallLockedItem(
                  item: AchievementPresentation(
                    definition,
                    collection,
                    AppStrings.of(context),
                  ),
                  objectWidth: 100,
                  primary: context.tokens.colors.textPrimary,
                  secondary: context.tokens.colors.textSecondary,
                  palette: const AchievementHallPalette(light: false),
                  focus: focus,
                  onInspect: () => inspected++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectTextFitBody(tester, body, collapsedLines: 2, long: long);
      expect(inspected, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('completed journey uses the catalog reward and gold finish', (
    tester,
  ) async {
    final ids = <String>[];
    await _openPage(
      tester,
      port: const _HallCollection(complete: true),
      readMilestone: (id) async {
        ids.add(id);
        return 1725;
      },
    );
    await _chooseJourney(tester);

    expect(ids, ['journey']);
    expect(find.text('公民点数 +1725'), findsOneWidget);
    expect(find.text('QV 物流站背景'), findsNothing);
    final rewardCopy = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('achievement-hall-completion')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
        .join('|');
    expect(rewardCopy, isNot(contains('背景')));
    expect(rewardCopy.toLowerCase(), isNot(contains('wallpaper')));
    expect(find.text('已获得'), findsOneWidget);
    final frame = tester.widget<DecoratedBox>(
      find.byKey(const Key('achievement-hall-completed-frame')),
    );
    final gold = AchievementHallPalette.gold.frame;
    expect(
      (frame.decoration as BoxDecoration).border,
      Border.all(color: gold, width: 2),
    );
    final scene = find.ancestor(
      of: find.byKey(const Key('achievement-hall-group-bridge:journey')),
      matching: find.byType(AchievementHallSceneCard),
    );
    final progress = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: scene,
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(progress.color, gold);
    expect(progress.value, 1);
  });

  testWidgets('incomplete journey shows unnumbered rewards without a catalog', (
    tester,
  ) async {
    await _openPage(tester);
    await _chooseJourney(tester);
    expect(find.text('公民点数'), findsOneWidget);
    expect(find.text('QV 物流站背景'), findsNothing);
    final rewardCopy = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('achievement-hall-completion')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
        .join('|');
    expect(rewardCopy, isNot(contains('背景')));
    expect(rewardCopy.toLowerCase(), isNot(contains('wallpaper')));
    expect(
      find.byKey(const Key('achievement-hall-reward-earned')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('achievement-hall-completed-frame')),
      findsNothing,
    );
  });

  for (final (state, hallCopy, detailCopy) in [
    (AchievementRarityState.ready, '暂无稀有度', null),
    (AchievementRarityState.sampleTooSmall, '样本不足', '样本不足'),
    (AchievementRarityState.unavailable, '暂时读不到稀有度', '暂时读不到稀有度'),
    (AchievementRarityState.pending, '暂无稀有度', null),
    (null, '暂无稀有度', null),
  ]) {
    testWidgets('hall and detail rarity copy for $state', (tester) async {
      await _openPage(tester, port: _HallCollection(rarityState: state));
      await _chooseJourney(tester);
      final item = find.byKey(
        const Key('achievement-hall-item-journey-pyro-all'),
      );
      final plaque = find.descendant(of: item, matching: find.text(hallCopy));
      expect(plaque, findsOneWidget);
      await tester.tap(item);
      await tester.pumpAndSettle();
      final detail = find.byType(AchievementDetail);
      expect(detail, findsOneWidget);
      expect(
        find.descendant(
          of: detail,
          matching: find.text(detailCopy ?? hallCopy),
        ),
        detailCopy == null ? findsNothing : findsOneWidget,
      );
    });
  }

  testWidgets('SCM exhibition shows the traditional name', (tester) async {
    const locale = Locale('zh', 'TW');
    await _openPage(
      tester,
      locale: locale,
      scmPort: const _SpecialHallCollection(type: 'EVENT_LIMITED'),
    );
    final group = find.byKey(
      const Key('achievement-hall-group-scm:scm-EVENT_LIMITED'),
    );
    await tester.ensureVisible(group);
    await tester.tap(group);
    await tester.pumpAndSettle();
    expect(find.text('簽到達人'), findsWidgets);
  });

  testWidgets('scene cards keep empty halls selectable by click and arrows', (
    tester,
  ) async {
    await _openPage(tester);

    final sidebar = find.byKey(const Key('achievement-hall-sidebar'));
    final panel = find.byKey(const Key('achievement-hall-panel'));
    final cards = find.descendant(
      of: sidebar,
      matching: find.byType(AchievementHallSceneCard),
    );
    expect(cards, findsNWidgets(5));
    expect(
      tester.getSize(cards.first).width,
      AchievementHallDensity.medium.rail,
    );
    expect(tester.getSize(cards.first).height, greaterThanOrEqualTo(112));
    final journey = find.byKey(
      const Key('achievement-hall-group-bridge:journey'),
    );
    final contract = find.byKey(
      const Key('achievement-hall-group-bridge:contract'),
    );
    final emptyCard = find.ancestor(
      of: contract,
      matching: find.byType(AchievementHallSceneCard),
    );
    final opacity = find.descendant(
      of: emptyCard,
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(opacity.first).opacity, .4);
    expect(
      find.descendant(of: emptyCard, matching: find.byType(AchievementArt)),
      findsOneWidget,
    );

    await tester.tap(contract);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: panel,
        matching: find.text('0 / 19 · 0%', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('未收入 · 19')),
      findsOneWidget,
    );
    _focusOf(tester, contract).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_focusOf(tester, journey).hasPrimaryFocus, isTrue);
    expect(
      find.descendant(
        of: panel,
        matching: find.text('1 / 10 · 10%', findRichText: true),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_focusOf(tester, contract).hasPrimaryFocus, isTrue);

    final flightSchool = find.byKey(
      const Key('achievement-hall-group-bridge:flight-school'),
    );
    await tester.ensureVisible(flightSchool);
    await tester.tap(flightSchool);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: panel, matching: find.text('未收入 · 9')),
      findsOneWidget,
    );

    final hangar = find.byKey(
      const Key('achievement-hall-group-bridge:hangar'),
    );
    expect(
      find.descendant(of: sidebar, matching: find.text('已收入 0 / 19 · 0%')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sidebar, matching: find.text('已收入 0 / 15 · 0%')),
      findsOneWidget,
    );
    await tester.ensureVisible(hangar);
    await tester.tap(hangar);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: panel, matching: find.text('未收入 · 15')),
      findsOneWidget,
    );
    await tester.ensureVisible(contract);
    await tester.tap(contract);
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(820, 1000);
    await tester.pumpAndSettle();
    expect(cards, findsNothing);
    expect(tester.getSemantics(contract), isSemantics(isSelected: true));
    expect(tester.takeException(), isNull);
  });

  for (final (locale, tagline) in [
    (const Locale('zh', 'CN'), '从初入星海，一路走到法外之地'),
    (const Locale('zh', 'TW'), '從初入星海，一路走到法外之地'),
  ]) {
    testWidgets(
      'journey scene shows collection progress in ${locale.countryCode}',
      (tester) async {
        await _openPage(tester, locale: locale);
        final scene = find.ancestor(
          of: find.byKey(const Key('achievement-hall-group-bridge:journey')),
          matching: find.byType(AchievementHallSceneCard),
        );
        final progress = tester.widget<LinearProgressIndicator>(
          find.descendant(
            of: scene,
            matching: find.byType(LinearProgressIndicator),
          ),
        );
        expect(progress.value, .1);
        expect(find.text(tagline), findsNothing);
      },
    );
  }

  testWidgets('special scene card falls back to the achievement icon', (
    tester,
  ) async {
    await _openPage(tester, scmPort: const _SpecialHallCollection());

    final card = find.ancestor(
      of: find.byKey(const Key('achievement-hall-group-scm:scm-SPECIAL')),
      matching: find.byType(AchievementHallSceneCard),
    );
    expect(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is StarBridgeIcon &&
              widget.semantic == StarBridgeIconSemantic.achievement,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('formal hall shows collected and uncollected objects', (
    tester,
  ) async {
    final account = await _openPage(tester);

    final hall = find.byType(AchievementHallView);
    final summary = find.byKey(const Key('achievement-summary'));
    expect(find.text('列表'), findsNothing);
    expect(find.text('展厅'), findsNothing);
    expect(find.byKey(const Key('achievement-page-tabs')), findsNothing);
    expect(
      find.text(
        AppStrings.of(tester.element(hall)).text('navigation.achievements'),
      ),
      findsNothing,
    );
    // Totals now belong to the hall toolbar.
    expect(summary, findsOneWidget);
    expect(tester.widget<Text>(summary).textSpan!.toPlainText(), contains('%'));
    expect(hall, findsOneWidget);
    expect(find.byKey(const Key('achievement-hall-group-all')), findsOneWidget);

    await _chooseJourney(tester);
    final panel = find.byKey(const Key('achievement-hall-panel'));
    expect(
      find.descendant(
        of: panel,
        matching: find.text('1 / 10 · 10%', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.text('未收入 · 9'), findsOneWidget);

    final earned = find.byKey(
      const Key('achievement-hall-item-journey-pyro-all'),
    );
    final locked = find.byKey(
      const Key('achievement-hall-locked-item-journey-stanton'),
    );
    final heading = find.byKey(const Key('achievement-hall-locked-heading'));
    expect(
      tester.getRect(earned).bottom,
      lessThan(tester.getRect(heading).top),
    );
    expect(
      tester.getRect(heading).bottom,
      lessThan(tester.getRect(locked).top),
    );
    expect(
      find.descendant(of: locked, matching: find.text('3 / 4')),
      findsOneWidget,
    );

    for (final (tile, isLocked) in [(earned, false), (locked, true)]) {
      final frame = find.descendant(
        of: tile,
        matching: find.byType(AchievementHallObject),
      );
      final mark = find.descendant(
        of: tile,
        matching: find.byType(PointsCoinMark),
      );
      expect(mark, findsOneWidget);
      final frameRect = tester.getRect(frame);
      final art = find.descendant(
        of: frame,
        matching: find.byType(AchievementArt),
      );
      final artRect = tester.getRect(art);
      final inner = frameRect.deflate(AchievementHallObject.borderWidth);
      expect(artRect.left, closeTo(inner.left, .001));
      expect(artRect.top, closeTo(inner.top, .001));
      expect(artRect.width, closeTo(inner.width, .001));
      expect(artRect.height, closeTo(inner.height, .001));
      expect(tester.widget<AchievementArt>(art).cornerRadius, 0);
      final markRect = tester.getRect(mark);
      expect(markRect.left, closeTo(artRect.left + 12, 1));
      expect(markRect.center.dy, greaterThan(frameRect.center.dy));
      expect(markRect.bottom, lessThan(frameRect.bottom));
      final accent = tester.element(mark).tokens.colors.accent;
      const palette = AchievementHallPalette(light: false);
      expect(
        tester.widget<PointsCoinMark>(mark).color,
        isLocked ? palette.mutedPoints(accent) : accent,
      );
      final object = tester.widget<AchievementHallObject>(frame);
      final finish = AchievementHallObject.finishFor(object.quality);
      expect(
        object.borderColor,
        isLocked
            ? palette.lockedQualityEdge(finish, hover: false)
            : finish.frame,
      );
    }

    await tester.ensureVisible(locked);
    await tester.pumpAndSettle();
    await tester.tap(locked);
    await tester.pumpAndSettle();
    final detail = find.byType(AchievementDetail);
    expect(detail, findsOneWidget);
    expect(
      tester.widget<AchievementDetail>(detail).definition.id,
      'journey-stanton',
    );
    await tester.tap(find.byKey(const Key('achievement-detail-close')));
    await tester.pumpAndSettle();

    account.value = achievementTestAccount(2);
    await tester.pumpAndSettle();
    expect(hall, findsOneWidget);
  });

  testWidgets('wide sidebar switches categories by click and arrow keys', (
    tester,
  ) async {
    await _openPage(tester);
    final sidebar = find.byKey(const Key('achievement-hall-sidebar'));
    final scene = find.byKey(const Key('achievement-hall-completion'));
    expect(tester.getRect(sidebar).right, lessThan(tester.getRect(scene).left));
    final categories = find.descendant(
      of: sidebar,
      matching: find.byType(AchievementHallSceneCard),
    );
    expect(categories, findsAtLeastNWidgets(2));
    final initial = categories.first;
    final next = categories.at(1);
    Finder button(Finder card) =>
        find.descendant(of: card, matching: find.byType(SuitePressable));
    String name(Finder card) => tester
        .widget<Text>(
          find.descendant(of: card, matching: find.byType(Text)).first,
        )
        .data!;
    Finder title(String name) =>
        find.descendant(of: scene, matching: find.text(name));

    await tester.tap(button(next));
    await tester.pumpAndSettle();
    expect(title(name(next)), findsOneWidget);
    _focusOf(tester, button(next)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_focusOf(tester, button(initial)).hasPrimaryFocus, isTrue);
    expect(title(name(initial)), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_focusOf(tester, button(next)).hasPrimaryFocus, isTrue);
    expect(title(name(next)), findsOneWidget);
  });

  testWidgets('narrow hall keeps the category strip above the scene', (
    tester,
  ) async {
    await _openPage(tester, width: 820);
    expect(find.byKey(const Key('achievement-hall-sidebar')), findsNothing);
    final chip = find.byKey(const Key('achievement-hall-group-all'));
    final scene = find.byKey(const Key('achievement-hall-completion'));
    final semantics = tester.ensureSemantics();
    expect(tester.getSemantics(chip), isSemantics(isSelected: true));
    semantics.dispose();
    expect(tester.getRect(chip).bottom, lessThan(tester.getRect(scene).top));
  });

  testWidgets('category focus follows the selected category across 900', (
    tester,
  ) async {
    await _openPage(tester);
    await _chooseJourney(tester);
    final category = find.byKey(
      const Key('achievement-hall-group-bridge:journey'),
    );
    _focusOf(tester, category).requestFocus();
    await tester.pump();

    tester.view.physicalSize = const Size(820, 1000);
    await tester.pumpAndSettle();
    expect(_focusOf(tester, category).hasPrimaryFocus, isTrue);

    tester.view.physicalSize = const Size(1440, 1000);
    await tester.pumpAndSettle();
    expect(_focusOf(tester, category).hasPrimaryFocus, isTrue);
  });

  testWidgets('widening again leaves focus outside the categories', (
    tester,
  ) async {
    // The hall search is rebuilt at the breakpoint. Use a focus target that
    // stays mounted across both layouts.
    final outsideFocus = FocusNode();
    addTearDown(outsideFocus.dispose);
    await _openPage(
      tester,
      width: 820,
      floatingActionButton: FloatingActionButton(
        focusNode: outsideFocus,
        onPressed: () {},
        child: const Icon(Icons.search),
      ),
    );
    await _chooseJourney(tester);
    final category = find.byKey(
      const Key('achievement-hall-group-bridge:journey'),
    );
    _focusOf(tester, category).requestFocus();
    await tester.pump();
    expect(_focusOf(tester, category).hasPrimaryFocus, isTrue);

    tester.view.physicalSize = const Size(1440, 1000);
    await tester.pumpAndSettle();
    expect(_focusOf(tester, category).hasPrimaryFocus, isTrue);

    outsideFocus.requestFocus();
    await tester.pump();
    expect(outsideFocus.hasPrimaryFocus, isTrue);

    tester.view.physicalSize = const Size(820, 1000);
    await tester.pumpAndSettle();
    expect(outsideFocus.hasPrimaryFocus, isTrue);

    tester.view.physicalSize = const Size(1440, 1000);
    await tester.pumpAndSettle();
    expect(outsideFocus.hasPrimaryFocus, isTrue);
    expect(_focusOf(tester, category).hasPrimaryFocus, isFalse);
  });

  testWidgets('screen readers hear the selected scene card', (tester) async {
    await _openPage(tester);
    final handle = tester.ensureSemantics();

    SemanticsNode button(String id) =>
        tester.getSemantics(find.byKey(Key('achievement-hall-group-$id')));
    expect(button('all'), isSemantics(isSelected: true));
    expect(button('bridge:journey'), isSemantics(isSelected: false));
    expect(button('bridge:contract'), isSemantics(isSelected: false));
    handle.dispose();
  });

  testWidgets('widening scrolls a late focused category into the sidebar', (
    tester,
  ) async {
    await _openPage(
      tester,
      width: 820,
      scmPort: const _SpecialHallCollection(),
    );
    final late = find.byKey(
      const Key('achievement-hall-group-scm:scm-SPECIAL'),
    );
    await tester.ensureVisible(late);
    await tester.tap(late);
    await tester.pumpAndSettle();
    _focusOf(tester, late).requestFocus();
    await tester.pump();

    tester.view.physicalSize = const Size(1440, 380);
    await tester.pumpAndSettle();
    expect(_focusOf(tester, late).hasPrimaryFocus, isTrue);
    final sidebar = tester.getRect(
      find.byKey(const Key('achievement-hall-sidebar')),
    );
    final card = tester.getRect(late);
    expect(card.top, greaterThanOrEqualTo(sidebar.top - .5));
    expect(card.bottom, lessThanOrEqualTo(sidebar.bottom + .5));
  });

  testWidgets('D562 hall header searches, filters and orders by rarity', (
    tester,
  ) async {
    // A short list can preserve ties even without the catalog-order fallback.
    final tiedIds = achievementCatalog
        .where(
          (d) => d.source == AchievementSource.bridge && d.groupId != 'journey',
        )
        .take(29)
        .map((d) => d.id)
        .toList();
    final percentages = {
      for (final id in tiedIds) id: 310,
      'journey-lorville': 310,
      'journey-area18': 100,
      'journey-orison': 310,
      'journey-new-babbage': 700,
    };
    await _openPage(
      tester,
      port: _HallCollection(
        ownedIds: percentages.keys.toSet(),
        percentages: percentages,
      ),
    );
    final hall = find.byType(AchievementHallView);
    // Earned cards in the order shown; only cards in view are built.
    Future<List<String>> shown() async {
      final earned = <String>{};
      await allHallCardIds(
        tester,
        onStep: () => earned.addAll([
          for (final id in hallCardIds())
            if (find
                .byKey(Key('achievement-hall-item-$id'))
                .evaluate()
                .isNotEmpty)
              id,
        ]),
      );
      return earned.toList();
    }

    expect(find.byKey(const Key('achievement-hall-controls')), findsOneWidget);
    final all = await shown();
    expect(all, isNotEmpty);

    // Rarest first, with catalog order for ties and unknown rarity last.
    await chooseHallOption(tester, 'achievement-hall-sort', '稀有度');
    await tester.pumpAndSettle();
    expect((await shown()), [
      'journey-area18',
      ...tiedIds,
      'journey-lorville',
      'journey-orison',
      'journey-new-babbage',
      'journey-pyro-all',
    ]);

    // "尚未收藏" hides collected objects.
    await chooseHallOption(tester, 'achievement-hall-filter', '尚未收藏');
    await tester.pumpAndSettle();
    expect((await shown()), isEmpty);
    await chooseHallOption(tester, 'achievement-hall-filter', '全部');
    await tester.pumpAndSettle();

    // A search looks through every hall and keeps only matches.
    await tester.enterText(
      find.byKey(const Key('achievement-hall-search')),
      'zz-no-such-achievement',
    );
    await tester.pumpAndSettle();
    expect((await shown()), isEmpty);
    await tester.enterText(
      find.byKey(const Key('achievement-hall-search')),
      '',
    );
    await tester.pumpAndSettle();
    expect((await shown()).toSet(), all.toSet());

    // From another hall a search still finds an earned object elsewhere, and
    // the hall's own count does not follow filters (D562 R1 P2).
    final target = achievementCatalog.firstWhere((d) => d.id == all.first);
    final targetHall =
        'achievement-hall-group-${target.source.name}:${target.groupId}';
    final other = find.byWidgetPredicate((w) {
      final key = w.key;
      if (key is! ValueKey<String>) return false;
      return key.value.startsWith('achievement-hall-group-') &&
          key.value != 'achievement-hall-group-all' &&
          key.value != targetHall;
    });
    await tester.tap(other.first);
    await tester.pumpAndSettle();
    expect((await shown()), isNot(contains(target.id)));
    final completion = find.byKey(const Key('achievement-hall-completion'));
    String count() => tester
        .widgetList<Text>(
          find.descendant(of: completion, matching: find.byType(Text)),
        )
        .map((w) => w.data ?? '')
        .join('|');
    final before = count();
    await chooseHallOption(tester, 'achievement-hall-filter', '尚未收藏');
    await tester.pumpAndSettle();
    expect(count(), before);
    await chooseHallOption(tester, 'achievement-hall-filter', '全部');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('achievement-hall-search')),
      AchievementPresentation(
        target,
        tester.widget<AchievementHallView>(hall).collection,
        AppStrings.of(tester.element(hall)),
      ).name,
    );
    await tester.pumpAndSettle();
    expect((await shown()), contains(target.id));
    // Picking a category ends the search and switches at once.
    await tester.tap(other.first);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('achievement-hall-search')))
          .controller!
          .text,
      isEmpty,
    );
    expect((await shown()), isNot(contains(target.id)));
    expect(tester.takeException(), isNull);
  });
}

/// D572: hall targets are StarBridge rows and chips; their focus node sits on
/// the first traversable Focus under the control's key.
FocusNode _focusOf(WidgetTester tester, Finder control) {
  for (final element
      in find
          .descendant(
            of: control,
            matching: find.byType(Focus),
            matchRoot: true,
          )
          .evaluate()) {
    final node = (element.widget as Focus).focusNode;
    if (node != null && !node.skipTraversal && node.canRequestFocus) {
      return node;
    }
  }
  throw StateError('no focus node under $control');
}
