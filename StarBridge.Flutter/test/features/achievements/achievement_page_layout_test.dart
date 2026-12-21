import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_scene_card.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';
import 'package:starbridge_flutter/features/achievements/journey_station_markers.dart';

import 'package:starbridge_flutter/features/achievements/achievement_hall_view.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';

void main() {
  testWidgets('F capture compact collection across themes and widths', (
    tester,
  ) async {
    if (const String.fromEnvironment('ACHIEVEMENT_CAPTURE_DIR').isEmpty) return;
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    for (final appearance in AppearanceMode.values) {
      for (final width in [1200.0, 380.0, 320.0]) {
        await tester.pumpWidget(const SizedBox.shrink());
        sizeAchievementPageTest(
          tester,
          Size(width, width == 1200 ? 900 : 1400),
        );
        await tester.pumpWidget(
          achievementPageTestApp(
            account: account,
            appearance: appearance,
            textScale: width == 320 ? 1.5 : 1,
            port: PageTestRecords(
              {
                'first-entry': DateTime.utc(2026, 10, 8, 12),
                'hangar-home-1': DateTime.utc(2026, 10, 8, 12),
                'hangar-home-2': DateTime.utc(2026, 10, 9, 12),
                'hangar-collection-1': DateTime.utc(2026, 10, 10, 12),
              },
              {'hangar-home': 4, 'hangar-collection': 4, 'hangar-paths': 1},
            ),
          ),
        );
        await settleAchievementHall(tester);
        await tester.pumpAndSettle();
        await loadAchievementPagePreviewMaterial(tester);
        await captureAchievementPageTest(
          tester,
          'f-client-now-${appearance.name}-${width.toInt()}',
        );
        await tester.ensureVisible(hallCard('hangar-home-3'));
        await tester.pumpAndSettle();
        await tester.tap(hallCard('hangar-home-3'));
        await tester.pumpAndSettle();
        await captureAchievementPageTest(
          tester,
          'f-client-detail-${appearance.name}-${width.toInt()}',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    }
  });
  for (final locale in AppStrings.supportedLocales) {
    for (final appearance in AppearanceMode.values) {
      for (final width in [320.0, 800.0, 1200.0]) {
        testWidgets(
          'collection and inspector fit $locale $appearance at $width',
          (tester) async {
            sizeAchievementPageTest(tester, Size(width, 820));
            final account = ValueNotifier(achievementTestAccount(1));
            addTearDown(account.dispose);
            await tester.pumpWidget(
              achievementPageTestApp(
                account: account,
                port: PageTestRecords({}),
                locale: locale,
                appearance: appearance,
              ),
            );
            await settleAchievementHall(tester);
            await tester.pumpAndSettle();
            final strings = AppStrings.resolve(locale);
            expect(
              find.byKey(const Key('achievement-hall-filter')),
              findsOneWidget,
            );
            expect(
              find.text(strings.text('achievements.firstEntry.condition')),
              findsOneWidget,
            );
            expect(find.textContaining('0 / 16'), findsWidgets);
            final entry = hallCard('first-entry');
            final before = tester.getRect(entry);
            await tester.ensureVisible(entry);
            await tester.pumpAndSettle();
            final scrolled = tester.getRect(entry);
            await tester.tap(entry);
            await tester.pumpAndSettle();
            expect(tester.getRect(entry), scrolled);
            final dialog = tester.getRect(
              find.byKey(const Key('achievement-detail')),
            );
            expect(dialog.left, greaterThanOrEqualTo(0));
            expect(dialog.right, lessThanOrEqualTo(width));
            expect(dialog.bottom, lessThanOrEqualTo(820));
            await tester.tap(find.byKey(const Key('achievement-detail-close')));
            await tester.pumpAndSettle();
            expect(tester.getRect(entry), scrolled);
            expect(before.width, scrolled.width);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets(
    'opening and closing details preserves every row and scroll position',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 720));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      final catalog = List.generate(
        16,
        (i) => AchievementDefinition(
          id: 'synthetic-$i',
          nameKey: achievementCatalog.first.nameKey,
          conditionKey: achievementCatalog.first.conditionKey,
          memoryKey: achievementCatalog.first.memoryKey,
          earnedAsset: achievementCatalog.first.earnedAsset,
          lockedAsset: achievementCatalog.first.lockedAsset,
        ),
      );
      final awards = {
        for (var i = 0; i < 8; i++) 'synthetic-$i': DateTime.utc(2026, 10, 9),
      };
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          catalog: catalog,
          port: PageTestRecords(awards),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      for (final id in ['synthetic-4', 'synthetic-12']) {
        final entry = hallCard(id);
        await showHallCard(tester, entry);
        final geometry = {
          for (final id in hallCardIds()) id: tester.getRect(hallCard(id)),
        };
        final scroll = tester
            .widget<AchievementHallView>(find.byType(AchievementHallView))
            .scrollController
            .position;
        final pixels = scroll.pixels;
        await tester.tap(entry);
        await tester.pumpAndSettle();
        for (final id in geometry.keys) {
          expect(tester.getRect(hallCard(id)), geometry[id]);
        }
        expect(scroll.pixels, pixels);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('achievement-detail')), findsNothing);
        expect(scroll.pixels, pixels);
        for (final id in geometry.keys) {
          expect(tester.getRect(hallCard(id)), geometry[id]);
        }
        expect(hallFocus(tester, entry).hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('achievement-detail')), findsOneWidget);
        await tester.tap(find.byKey(const Key('achievement-detail-close')));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unknown records never claim zero; account changes dismiss old details',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 820));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      await tester.pumpWidget(achievementPageTestApp(account: account));
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('— / 16'), findsOneWidget);
      expect(hallCardIds(), isEmpty);
      expect(find.text('待确认'), findsNothing);
      // The filter's own choice carries the same words; no card may.
      expect(
        find.descendant(
          of: find.byKey(const Key('achievement-hall-panel')),
          matching: find.text('尚未收藏'),
        ),
        findsNothing,
      );
      expect(find.text('未获得'), findsNothing);
      await tester.pumpWidget(
        achievementPageTestApp(account: account, port: PageTestRecords({})),
      );
      await tester.pumpAndSettle();
      final knownCard = hallCard('first-entry');
      await tester.ensureVisible(knownCard);
      await tester.pumpAndSettle();
      await tester.tap(knownCard);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('achievement-detail')), findsOneWidget);
      account.value = achievementTestAccount(2, signedIn: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('achievement-detail')), findsNothing);
      await settleAchievementHall(tester);
      expect(find.text('登录后同步成就。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('SCM 就绪、星海舰桥记录未知时，不把未知写成没有收藏', (tester) async {
    sizeAchievementPageTest(tester, const Size(1200, 820));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        scmPort: const PageTestScmRecords(),
        catalog: achievementCatalog,
      ),
    );
    await settleAchievementHall(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('achievement-bridge-notice')), findsOneWidget);
    expect(find.textContaining('已收藏 — / '), findsOneWidget);
    final journey = achievementCatalog.firstWhere(
      (d) => d.id == 'journey-lorville',
    );
    await tester.ensureVisible(
      find.byKey(
        Key('achievement-hall-group-${journey.source.name}:${journey.groupId}'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        Key('achievement-hall-group-${journey.source.name}:${journey.groupId}'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('待确认'), findsNothing);
    expect(find.text('你的星海收藏，从这里开始。'), findsNothing);
    expect(find.text('暂时无法确认已获得的成就。'), findsOneWidget);
    expect(hallCardIds(), isEmpty);
    expect(find.text('尚未收藏'), findsOneWidget, reason: '只有筛选项');
    expect(tester.takeException(), isNull);
  });

  testWidgets('四城抵达条目：名字、未解锁图、总成就进度 x / 4', (tester) async {
    sizeAchievementPageTest(tester, const Size(1200, 820));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        catalog: achievementCatalog,
        port: PageTestRecords(
          {
            'journey-lorville': DateTime.utc(2026, 12, 20),
            'journey-orison': DateTime.utc(2026, 12, 21),
          },
          {'journey-stanton': 2},
        ),
      ),
    );
    await settleAchievementHall(tester);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('achievement-hall-group-bridge:journey')),
    );
    await tester.pumpAndSettle();
    final ids = (await allHallCardIds(tester)).toSet();
    expect(
      ids,
      containsAll([
        'journey-lorville',
        'journey-area18',
        'journey-orison',
        'journey-new-babbage',
        'journey-stanton',
        'journey-levski',
        'journey-pyro-majors',
        'journey-pyro-all',
        'journey-grimhex',
      ]),
    );
    for (final (id, name) in [
      ('journey-lorville', '罗威尔黄昏'),
      ('journey-area18', '霓虹十八区'),
      ('journey-orison', '云上奥里森'),
      ('journey-new-babbage', '雪落新巴贝奇'),
      ('journey-stanton', '巡礼斯坦顿'),
      ('journey-grimhex', '法外六角湾'),
    ]) {
      await showHallCard(tester, hallCard(id));
      expect(find.text(name), findsOneWidget);
    }
    await showHallCard(tester, hallCard('journey-stanton'));
    expect(find.textContaining('2 / 4'), findsWidgets, reason: '总成就显示已抵达 2 座');
    expect(tester.takeException(), isNull);
  });

  for (final allStations in [false, true]) {
    testWidgets(
      'Pyro marker progress stays hidden and server-owned ($allStations)',
      (tester) async {
        sizeAchievementPageTest(tester, const Size(1200, 820));
        final account = ValueNotifier(achievementTestAccount(1));
        addTearDown(account.dispose);
        final markers = allStations
            ? pyroStationMarkers
            : pyroMajorStationMarkers.take(2);
        await tester.pumpWidget(
          achievementPageTestApp(
            account: account,
            catalog: achievementCatalog,
            port: PageTestRecords({
              for (final id in markers) id: DateTime.utc(2026, 10, 30),
            }),
          ),
        );
        await settleAchievementHall(tester);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('achievement-hall-group-bridge:journey')),
        );
        await tester.pumpAndSettle();
        // The hall opens by progress; read it in catalogue order.
        await chooseHallOption(tester, 'achievement-hall-sort', '目录顺序');
        var shown = <String>[];
        List<String> visibleIds() => shown;
        void expectNoMarkers() {
          expect(
            visibleIds().where((id) => id.startsWith('journey-station-')),
            isEmpty,
          );
          for (final id in markers) {
            expect(find.textContaining(id), findsNothing);
          }
        }

        shown = await allHallCardIds(tester);
        expectNoMarkers();
        expect(
          visibleIds()
              .where((id) => id == 'first-entry' || id.startsWith('journey-'))
              .toList(),
          [
            'first-entry',
            'journey-lorville',
            'journey-area18',
            'journey-orison',
            'journey-new-babbage',
            'journey-stanton',
            'journey-levski',
            'journey-pyro-majors',
            'journey-pyro-all',
            'journey-grimhex',
          ],
        );
        for (final (id, text) in [
          ('journey-pyro-majors', allStations ? '3 / 3' : '2 / 3'),
          ('journey-pyro-all', allStations ? '11 / 11' : '2 / 11'),
        ]) {
          final entry = hallCard(id);
          await showHallCard(tester, entry);
          expect(
            find.descendant(of: entry, matching: find.text(text)),
            findsOneWidget,
          );
          final art = tester.widget<AchievementArt>(
            find.descendant(of: entry, matching: find.byType(AchievementArt)),
          );
          expect(art.earned, isFalse);
        }
        // Markers alone never unlock anything shown on the page.
        expect(
          tester
              .widgetList<AchievementArt>(find.byType(AchievementArt))
              .where((art) => art.earned),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('station markers stay out of search and collected counts', (
    tester,
  ) async {
    sizeAchievementPageTest(tester, const Size(1200, 950));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        catalog: achievementCatalog,
        port: PageTestRecords({
          'journey-levski': DateTime.utc(2026, 10, 30),
          for (final id in pyroStationMarkers) id: DateTime.utc(2026, 10, 30),
        }),
        scmPort: const PageTestScmRecords(),
      ),
    );
    await settleAchievementHall(tester);
    await tester.pumpAndSettle();
    final journey = achievementCatalog.where((d) => d.groupId == 'journey');
    final group = find.byKey(
      const Key('achievement-hall-group-bridge:journey'),
    );
    expect(
      find.descendant(
        of: find.ancestor(
          of: group,
          matching: find.byType(AchievementHallSceneCard),
        ),
        matching: find.text('已收入 1 / ${journey.length} · 10%'),
      ),
      findsOneWidget,
      reason: 'only Levski is collected; 23 markers add nothing',
    );
    for (final query in ['station', 'rr-p2', '死局']) {
      await tester.enterText(
        find.byKey(const Key('achievement-hall-search')),
        query,
      );
      await tester.pumpAndSettle();
      final ids = await allHallCardIds(tester);
      expect(ids.where((id) => id.startsWith('journey-station-')), isEmpty);
      if (query == '死局') expect(ids, contains('journey-pyro-majors'));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'earned state uses approved original and keeps condition in inspector',
    (tester) async {
      sizeAchievementPageTest(tester, const Size(1200, 820));
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          port: PageTestRecords({'first-entry': DateTime.utc(2026, 10, 9)}),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 / 16'), findsWidgets);
      expect(find.text('星汉灿烂，若出其里'), findsNothing);
      expect(find.text('让星海舰桥首次确认你已进入《星际公民》游戏服务器'), findsNothing);
      expect(
        tester
            .widget<AchievementArt>(
              find.descendant(
                of: hallCard('first-entry'),
                matching: find.byType(AchievementArt),
              ),
            )
            .earned,
        isTrue,
      );
      await tester.tap(hallCard('first-entry'));
      await tester.pumpAndSettle();
      expect(find.text('让星海舰桥首次确认你已进入《星际公民》游戏服务器'), findsOneWidget);
      expect(find.textContaining('获得于'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('large type remains readable in collection and detail', (
    tester,
  ) async {
    sizeAchievementPageTest(tester, const Size(320, 700));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        textScale: 2,
        port: PageTestRecords({}),
      ),
    );
    await settleAchievementHall(tester);
    await tester.pumpAndSettle();
    final entry = hallCard('first-entry');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('achievement-detail')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capture the actual Flutter page and inspector', (tester) async {
    const captureDirectory = String.fromEnvironment('ACHIEVEMENT_CAPTURE_DIR');
    if (captureDirectory.isEmpty) return;
    sizeAchievementPageTest(tester, const Size(1200, 820));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await tester.runAsync(() async {
      for (final font in {
        'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
        'Saira': 'assets/fonts/Saira-VF.ttf',
        'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
        'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
        'Source Code Pro': 'assets/fonts/SourceCodeVF-Upright.ttf',
      }.entries) {
        await (FontLoader(
          font.key,
        )..addFont(rootBundle.load(font.value))).load();
      }
    });
    for (final appearance in AppearanceMode.values) {
      await tester.pumpWidget(
        achievementPageTestApp(account: account, appearance: appearance),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final context = tester.element(find.byType(AchievementsPage));
        for (final asset in [
          achievementCatalog.first.lockedAsset,
          achievementCatalog.first.earnedAsset,
        ]) {
          await precacheImage(AssetImage(asset), context);
        }
      });
      await tester.pumpAndSettle();
      await captureAchievementPageTest(
        tester,
        'flutter-${appearance.name}-unavailable',
      );
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          appearance: appearance,
          port: PageTestRecords({}),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      await captureAchievementPageTest(
        tester,
        'flutter-${appearance.name}-locked',
      );
      await tester.tap(hallCard('first-entry'));
      await tester.pumpAndSettle();
      await captureAchievementPageTest(
        tester,
        'flutter-${appearance.name}-detail',
      );
      await tester.tap(find.byKey(const Key('achievement-detail-close')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        achievementPageTestApp(
          account: account,
          appearance: appearance,
          port: PageTestRecords({'first-entry': DateTime.utc(2026, 10, 9)}),
        ),
      );
      await settleAchievementHall(tester);
      await tester.pumpAndSettle();
      await captureAchievementPageTest(
        tester,
        'flutter-${appearance.name}-earned',
      );
    }
  });
}
