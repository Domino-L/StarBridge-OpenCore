import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';

import 'package:starbridge_flutter/features/achievements/achievement_hall_scene_card.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount, DeferredAchievementPort;
import 'achievement_page_test_support.dart';

void main() {
  for (final cached in [false, true]) {
    testWidgets(
      'F directory collection bars retain confirmed counts cached=$cached',
      (tester) async {
        sizeAchievementPageTest(tester, const Size(1200, 950));
        final account = ValueNotifier(achievementTestAccount(1));
        addTearDown(account.dispose);
        await tester.pumpWidget(
          achievementPageTestApp(
            account: account,
            catalog: futureAchievementPageCatalog(8, groupCount: 4),
            appearance: cached ? AppearanceMode.light : AppearanceMode.dark,
            port: PageTestRecords(
              {
                'future-0-1': DateTime.utc(2026, 10, 1),
                'future-0-2': DateTime.utc(2026, 10, 2),
                'future-4': DateTime.utc(2026, 10, 3),
                'future-1': DateTime.utc(2026, 10, 4),
              },
              null,
              cached ? DateTime.utc(2026, 10, 5) : null,
            ),
          ),
        );
        await settleAchievementHall(tester);
        await tester.pumpAndSettle();
        double? value(String id) => tester
            .widget<LinearProgressIndicator>(
              find.descendant(
                of: find.ancestor(
                  of: find.byKey(Key('achievement-hall-group-$id')),
                  matching: find.byType(AchievementHallSceneCard),
                ),
                matching: find.byType(LinearProgressIndicator),
              ),
            )
            .value;
        expect(value('all'), 2 / 8);
        expect(value('bridge:g0'), .5);
        expect(value('bridge:g1'), .5);
        expect(value('bridge:g2'), 0);
        expect(
          find.byKey(const Key('achievement-hall-group-earned')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const Key('achievement-hall-group-bridge:g1')),
        );
        await tester.pumpAndSettle();
        await chooseHallOption(tester, 'achievement-hall-filter', '尚未收藏');
        await tester.pumpAndSettle();
        expect(value('bridge:g1'), .5);
        await loadAchievementPagePreviewMaterial(tester);
        await captureAchievementPageTest(
          tester,
          'f-directory-progress-${cached ? 'light-cached' : 'dark'}',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('hall totals do not display an unknown source as zero', (
    tester,
  ) async {
    sizeAchievementPageTest(tester, const Size(1200, 950));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        scmPort: const PageTestScmRecords(),
      ),
    );
    await settleAchievementHall(tester);
    await tester.pumpAndSettle();
    // The toolbar never counts an unread source as zero.
    final summary = tester.widget<Text>(
      find.byKey(const Key('achievement-summary')),
    );
    expect(summary.textSpan!.toPlainText(), contains('—'));
    expect(
      find.byKey(const Key('achievement-hall-group-scm:scm-NORMAL')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'SCM catalog uses F directory, official copy, decimals and owner cleanup',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 950));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          port: PageTestRecords({}),
          scmPort: const PageTestScmRecords(),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      await loadAchievementPagePreviewMaterial(tester);
      expect(find.byKey(const Key('achievement-hall-search')), findsOneWidget);
      // Overview recent wall and near-target cards share the display mapping.
      expect(find.text('A title'), findsWidgets);
      expect(find.text('SCM collection 1'), findsNothing);
      expect(
        find.byKey(const Key('achievement-hall-group-scm:scm-NORMAL')),
        findsOneWidget,
      );
      await captureAchievementPageTest(tester, 'scm-overview-dark-1200');
      await tester.tap(
        find.byKey(const Key('achievement-hall-group-scm:scm-NORMAL')),
      );
      await tester.pumpAndSettle();
      expect(find.text('A title'), findsWidgets);
      expect(find.text('1.2 / 2.5'), findsWidgets);
      await captureAchievementPageTest(tester, 'scm-group-dark-1200');
      await tester.enterText(
        find.byKey(const Key('achievement-hall-search')),
        'A title',
      );
      await tester.pumpAndSettle();
      expect(hallCard('scm-1'), findsOneWidget);
      expect(find.text('A title'), findsWidgets);
      await tester.enterText(
        find.byKey(const Key('achievement-hall-search')),
        '',
      );
      await tester.pumpAndSettle();
      await tester.tap(hallCard('scm-1'));
      await tester.pumpAndSettle();
      expect(find.text('已收藏 · SCM · 史诗'), findsOneWidget);
      expect(find.text('Original SCM condition'), findsWidgets);
      final detail = find.byKey(const Key('achievement-detail'));
      expect(
        find.descendant(of: detail, matching: find.text('A title')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: detail,
          matching: find.text('Original SCM description'),
        ),
        findsOneWidget,
      );
      await captureAchievementPageTest(tester, 'scm-detail-dark-1200');
      account.value = achievementTestAccount(2, signedIn: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('achievement-detail')), findsNothing);
      expect(find.text('A title'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('SCM source failure retains Bridge collection in compact mode', (
    tester,
  ) async {
    sizeAchievementPageTest(tester, const Size(540, 950));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        port: PageTestRecords({'first-entry': DateTime.utc(2026, 10, 1)}),
        scmPort: const UnavailableAchievementCollection(),
        appearance: AppearanceMode.light,
      ),
    );
    await settleAchievementHall(tester);
    await tester.pumpAndSettle();
    await loadAchievementPagePreviewMaterial(tester);
    expect(find.text('初入星海'), findsOneWidget);
    expect(find.byKey(const Key('achievement-scm-notice')), findsOneWidget);
    await captureAchievementPageTest(tester, 'scm-unavailable-light-540');
    expect(tester.takeException(), isNull);
  });
  testWidgets('hall shows four earned cards and twelve locked levels', (
    tester,
  ) async {
    sizeAchievementPageTest(tester, const Size(1200, 900));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        port: PageTestRecords(
          {
            'first-entry': DateTime.utc(2026, 10, 8),
            'hangar-home-1': DateTime.utc(2026, 10, 8),
            'hangar-home-2': DateTime.utc(2026, 10, 9),
            'hangar-collection-1': DateTime.utc(2026, 10, 10),
          },
          {'hangar-home': 4, 'hangar-collection': 4, 'hangar-paths': 1},
        ),
      ),
    );
    await settleAchievementHall(tester);
    await tester.pumpAndSettle();
    await loadAchievementPagePreviewMaterial(tester);
    expect(find.byKey(const Key('achievement-hall-search')), findsOneWidget);
    expect(find.text('已收藏 4 / 16 · 25%'), findsOneWidget);
    expect(await allHallCardIds(tester), hasLength(16));
    final earnedArt = find.descendant(
      of: hallCard('first-entry'),
      matching: find.byType(AchievementArt),
    );
    expect(
      tester.widget<AchievementArt>(earnedArt).size,
      inInclusiveRange(110, 156),
    );
    // Each series shows progress only on its next level: home III and
    // collection II both need 5 and both have 4.
    for (final next in ['hangar-home-3', 'hangar-collection-2']) {
      expect(
        find.descendant(of: hallCard(next), matching: find.text('4 / 5')),
        findsOneWidget,
      );
    }
    expect(find.text('4 / 5'), findsNWidgets(2));
    expect(find.text('查看详情'), findsNothing);
    await captureAchievementPageTest(tester, 'f-client-now-dark-1200');
    final third = hallCard('hangar-home-3');
    await tester.ensureVisible(third);
    await tester.pumpAndSettle();
    await tester.tap(third);
    await tester.pumpAndSettle();
    expect(find.text('还差 1 艘'), findsOneWidget);
    expect(find.text('舰队成军 · III'), findsWidgets);
    expect(
      find.byKey(const Key('achievement-date-hangar-home-3')),
      findsNothing,
    );
    for (var level = 1; level <= 5; level++) {
      expect(
        find.byKey(Key('achievement-series-position-hangar-home-$level')),
        findsOneWidget,
      );
    }
    await captureAchievementPageTest(tester, 'f-client-detail-dark-1200');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'F details return focus to last viewed offscreen item without moving any card',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 720));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      final catalog = futureAchievementPageCatalog(40, groupCount: 1);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          catalog: catalog,
          port: PageTestRecords({
            for (final d in catalog) d.id: DateTime.utc(2026, 10, 8),
          }),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      final pixels = scroll.offset;
      final geometry = {
        for (final id in hallCardIds()) id: tester.getRect(hallCard(id)),
      };
      await tester.tap(hallCard('future-0'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 39; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
      }
      expect(find.byKey(const Key('achievement-detail-next')), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const Key('achievement-detail-next')),
            )
            .onPressed,
        isNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focusContext = FocusManager.instance.primaryFocus!.context!;
      var inside = false;
      focusContext.visitAncestorElements((e) {
        if (e.widget is Dialog) inside = true;
        return true;
      });
      expect(inside, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final last = hallCard('future-39');
      expect(hallFocus(tester, last).hasFocus, isTrue);
      expect(tester.getRect(last).top, greaterThan(720));
      expect(scroll.offset, pixels);
      for (final id in geometry.keys) {
        expect(tester.getRect(hallCard(id)), geometry[id]);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('hall search and filter work with a large catalog', (
    tester,
  ) async {
    sizeAchievementPageTest(tester, const Size(1200, 1000));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    final catalog = futureAchievementPageCatalog(100, groupCount: 4);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        catalog: catalog,
        port: PageTestRecords(
          {
            for (var i = 0; i < 70; i++)
              'future-$i': DateTime.utc(2026, 10, 1 + i % 15),
          },
          {for (var i = 0; i < 100; i++) 'future-$i': i + 1},
        ),
      ),
    );
    await settleAchievementHall(tester);
    await tester.pumpAndSettle();
    expect(await allHallCardIds(tester), hasLength(100));
    final search = find.byKey(const Key('achievement-hall-search'));
    await tester.enterText(search, 'Future 99');
    await tester.pumpAndSettle();
    expect(await allHallCardIds(tester), ['future-99']);
    await chooseHallOption(tester, 'achievement-hall-filter', '已收藏');
    await tester.pumpAndSettle();
    expect(hallCardIds(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final locale in AppStrings.supportedLocales) {
    for (final appearance in AppearanceMode.values) {
      for (final width in [320.0, 380.0]) {
        testWidgets(
          'F directory fits $locale $appearance at $width with 1.5x text',
          (tester) async {
            sizeAchievementPageTest(tester, Size(width, 1000));
            final account = ValueNotifier(achievementTestAccount(1));
            addTearDown(account.dispose);
            await tester.pumpWidget(
              achievementPageTestApp(
                account: account,
                catalog: futureAchievementPageCatalog(100, groupCount: 4),
                port: PageTestRecords({}),
                locale: locale,
                appearance: appearance,
                textScale: 1.5,
              ),
            );
            await settleAchievementHall(tester);
            await tester.pumpAndSettle();
            expect(
              find.byKey(const Key('achievement-hall-filter')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('achievement-hall-sort')),
              findsOneWidget,
            );
            expect(
              tester
                  .getRect(find.byKey(const Key('achievement-hall-search')))
                  .right,
              lessThanOrEqualTo(width),
            );
            expect(tester.takeException(), isNull);
            if (locale == const Locale('zh', 'CN') && width == 320) {
              await loadAchievementPagePreviewMaterial(tester);
              await captureAchievementPageTest(
                tester,
                'f-client-future-${appearance.name}-320-large',
              );
            }
          },
        );
      }
    }
  }
  testWidgets(
    'F hidden and SCM presentation never exposes hidden conditions or grants from progress',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 900));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      final first = achievementCatalog.first;
      final hidden = AchievementDefinition(
        id: 'hidden',
        nameKey: 'Secret name',
        conditionKey: 'Secret condition',
        memoryKey: first.memoryKey,
        earnedAsset: first.earnedAsset,
        lockedAsset: first.lockedAsset,
        hidden: true,
        source: AchievementSource.scm,
        rarity: AchievementRarity.rare,
      );
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          catalog: [
            achievementCatalog.firstWhere((d) => d.id == 'hangar-home-1'),
            hidden,
          ],
          port: PageTestRecords({}, {'hangar-home': 20}),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('已收藏 0 / 2'), findsOneWidget);
      expect(find.text('Secret condition'), findsNothing);
      expect(find.text('稀有'), findsNothing);
      await tester.tap(hallCard('hidden'));
      await tester.pumpAndSettle();
      expect(find.text('尚未收藏 · SCM · 稀有'), findsOneWidget);
      expect(find.text('Secret name'), findsNothing);
      expect(find.text('Secret condition'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('条件已满足，等待授奖确认'), findsOneWidget);
      expect(find.text('舰队成军 · I'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cold loading never paints unknown achievements as locked', (
    tester,
  ) async {
    final account = ValueNotifier(achievementTestAccount(1));
    final port = DeferredAchievementPort();
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(account: account, port: port),
    );
    await settleAchievementHall(tester);
    await tester.pump();
    expect(hallCardIds(), isEmpty);
    expect(hallCard('first-entry'), findsNothing);
    port.requests.single.completion.complete(
      AchievementCollection(
        generation: 1,
        status: AchievementCollectionStatus.ready,
        earnedAt: {'first-entry': DateTime.utc(2026, 9, 4)},
      ),
    );
    await tester.pumpAndSettle();
    final art = find.descendant(
      of: hallCard('first-entry'),
      matching: find.byType(AchievementArt),
    );
    expect(tester.widget<AchievementArt>(art).earned, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final width in [1400.0, 900.0, 400.0]) {
    testWidgets('toolbar ends with refresh and keeps its spacing at $width', (
      tester,
    ) async {
      sizeAchievementPageTest(tester, Size(width, 900));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          port: PageTestRecords({'first-entry': DateTime.utc(2026, 9, 4)}),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      Rect rect(String key) => tester.getRect(find.byKey(Key(key)));
      final row = rect('achievement-hall-controls');
      final refresh = rect('achievement-refresh');
      final totals = [
        rect('achievement-summary').right,
        rect('achievement-total-points').right,
      ].reduce((a, b) => a > b ? a : b);
      expect(refresh.left - totals, inInclusiveRange(11, 24));
      expect(refresh.right, lessThanOrEqualTo(row.right + 1));
      // On the wide page the row still reaches the right edge: no hole is left
      // where the idea button used to be.
      if (width == 1400) expect(row.right - refresh.right, lessThan(12));
      expect(find.byKey(const Key('achievement-contribute')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'network outage shows confirmed collection and clears on logout',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 900));
      final account = ValueNotifier(
        achievementTestAccount(
          1,
          retainedReadId: '0123456789abcdef0123456789abcdef',
        ),
      );
      addTearDown(account.dispose);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          port: PageTestRecords(
            {'first-entry': DateTime.utc(2026, 9, 4)},
            null,
            DateTime.utc(2026, 9, 5),
          ),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('achievement-cached-notice')),
        findsOneWidget,
      );
      expect(find.textContaining('已收藏 1'), findsWidgets);
      expect(find.byKey(const Key('achievement-contribute')), findsNothing);
      account.value = achievementTestAccount(1, signedIn: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('achievement-cached-notice')), findsNothing);
      expect(find.textContaining('已收藏 1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'offline page retains confirmed collection and clears on mode change',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 900));
      final mode = PageTestOfflineMode();
      final account = ValueNotifier(achievementTestAccount(1, signedIn: false));
      addTearDown(mode.dispose);
      addTearDown(account.dispose);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          mode: mode,
          port: PageTestRecords(
            {'first-entry': DateTime.utc(2026, 9, 4)},
            null,
            DateTime.utc(2026, 9, 5),
          ),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('achievement-cached-notice')),
        findsOneWidget,
      );
      expect(find.textContaining('上次同步的收藏'), findsOneWidget);
      expect(find.byKey(const Key('achievement-contribute')), findsNothing);
      expect(find.textContaining('已收藏 1'), findsWidgets);
      mode.clear();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('achievement-cached-notice')), findsNothing);
      expect(find.textContaining('已收藏 1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'hangar detail navigates individual levels and shows each award date',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 900));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      final date = DateTime.utc(2026, 10, 9);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          port: PageTestRecords(
            {'hangar-home-1': date, 'hangar-home-2': date},
            {'hangar-home': 4, 'hangar-collection': 2, 'hangar-paths': 1},
          ),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      await loadAchievementPagePreviewMaterial(tester);
      expect(find.text('舰队成军 · II'), findsOneWidget);
      expect(find.text('型号收藏家 · I'), findsOneWidget);
      final entry = hallCard('hangar-home-2');
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      final before = tester.getRect(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(tester.getRect(entry), before);
      expect(
        find.byKey(const Key('achievement-date-hangar-home-2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('achievement-date-hangar-home-1')),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('achievement-date-hangar-home-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('achievement-date-hangar-home-2')),
        findsNothing,
      );
      final detail = find.byKey(const Key('achievement-detail'));
      Finder inDetail(String text) =>
          find.descendant(of: detail, matching: find.text(text));
      // Arrows follow the list order, so open each level from its own card.
      Future<void> open(String id) async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(detail, findsNothing);
        final card = hallCard(id);
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        await tester.tap(card);
        await tester.pumpAndSettle();
      }

      await open('hangar-home-3');
      expect(inDetail('舰队成军 · III'), findsOneWidget);
      expect(inDetail('4 / 5'), findsOneWidget);
      // IV is above the next level: requirement only, no shared count.
      await open('hangar-home-4');
      expect(inDetail('舰队成军 · IV'), findsOneWidget);
      expect(inDetail('4 / 10'), findsNothing);
      expect(
        find.descendant(
          of: detail,
          matching: find.byType(LinearProgressIndicator),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await captureAchievementPageTest(tester, 'hangar-five-ranks-detail');
    },
  );
  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en', 'US'),
  ]) {
    for (final width in [320.0, 1200.0]) {
      testWidgets(
        'series position fits ${locale.toLanguageTag()} at $width with large text and unknown progress',
        (tester) async {
          sizeAchievementPageTest(tester, Size(width, 900));
          final account = ValueNotifier(achievementTestAccount(1));
          addTearDown(account.dispose);
          await tester.pumpWidget(
            achievementPageTestApp(
              account: account,
              locale: locale,
              textScale: 1.8,
              port: PageTestRecords({}),
            ),
          );
          await settleAchievementHall(tester);
          await tester.pumpAndSettle();
          final entry = hallCard('hangar-paths-1');
          await showHallCard(tester, entry);
          await tester.pumpAndSettle();
          await tester.tap(entry);
          await tester.pumpAndSettle();
          for (var rank = 1; rank <= 5; rank++) {
            expect(
              find.byKey(Key('achievement-series-position-hangar-paths-$rank')),
              findsOneWidget,
            );
          }
          // Hangar not read yet: never an invented 0, no bar (scheduler 11-11).
          expect(
            find.descendant(
              of: find.byKey(const Key('achievement-detail')),
              matching: find.byType(LinearProgressIndicator),
            ),
            findsNothing,
          );
          expect(
            find.textContaining(
              AppStrings.resolve(locale).text('achievements.hangarPending'),
            ),
            findsWidgets,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
