// Real-page captures for the 0.7.4 achievements page redesign discussion.
// Runs only with --dart-define=ACHIEVEMENT_CAPTURE_DIR=<dir>; otherwise every
// test returns immediately. Test-only fixtures, never product data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_view.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';
import 'package:starbridge_flutter/features/achievements/scm_achievement_wire.dart';

import 'achievement_hall_test_helpers.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;

const _dir = String.fromEnvironment('ACHIEVEMENT_CAPTURE_DIR');
const _visual = String.fromEnvironment('ACHIEVEMENT_CAPTURE_VISUAL');

/// Captures an account with nothing collected yet (holo deck fallback).
const _empty = bool.fromEnvironment('ACHIEVEMENT_CAPTURE_EMPTY');

final _earned = <String, DateTime>{
  'first-entry': DateTime.utc(2026, 9, 2, 20),
  'journey-lorville': DateTime.utc(2026, 9, 3, 21),
  'journey-area18': DateTime.utc(2026, 9, 5, 22),
  'journey-new-babbage': DateTime.utc(2026, 9, 12, 19),
  'journey-levski': DateTime.utc(2026, 10, 2, 23),
  'journey-pyro-majors': DateTime.utc(2026, 10, 20, 21),
  'journey-pyro-all': DateTime.utc(2026, 11, 21, 22),
  'contract-first': DateTime.utc(2026, 9, 6, 20),
  'contract-tsg-complete': DateTime.utc(2026, 11, 2, 21),
  'contract-tsg-swift': DateTime.utc(2026, 11, 18, 21, 40),
  'hangar-home-1': DateTime.utc(2026, 9, 2, 20),
  'hangar-home-2': DateTime.utc(2026, 9, 2, 20),
  'hangar-home-3': DateTime.utc(2026, 9, 2, 20),
  'hangar-collection-1': DateTime.utc(2026, 9, 2, 20),
  'hangar-collection-2': DateTime.utc(2026, 9, 2, 20),
  'hangar-paths-1': DateTime.utc(2026, 9, 2, 20),
  'hangar-paths-2': DateTime.utc(2026, 9, 2, 20),
};

class _Own implements AchievementCollectionPort {
  _Own({required this.journeyProgress});

  final bool journeyProgress;

  @override
  Future<AchievementCollection> read({required int generation}) async =>
      AchievementCollection(
        generation: generation,
        status: AchievementCollectionStatus.ready,
        earnedAt: _empty ? const {} : _earned,
        progress: {
          'hangar-home': 7,
          'hangar-collection': 6,
          'hangar-paths': 3,
          if (journeyProgress) 'journey-stanton': 3,
        },
        percentages: const {
          'first-entry': 9800,
          'journey-lorville': 4100,
          'journey-area18': 3900,
          'journey-new-babbage': 3300,
          'journey-levski': 1240,
          'journey-pyro-majors': 900,
          'journey-pyro-all': 310,
          'contract-first': 6320,
          'contract-tsg-complete': 1500,
          'contract-tsg-swift': 180,
          'hangar-home-3': 5200,
          'hangar-collection-2': 6100,
          'hangar-paths-2': 5800,
        },
        tiers: const {
          'journey-pyro-all': 'veryRare',
          'contract-tsg-swift': 'veryRare',
          'journey-levski': 'rare',
        },
      );
}

Map<String, Object?> _row(
  int i,
  String title,
  String type,
  String rarity,
  bool owned,
) => {
  'id': 'scm-$i',
  'name': 'scm_$i',
  'title': title,
  'description': title,
  'condition': '按 SCM 规则获得',
  'imageUrl': null,
  'rarity': rarity,
  'type': type,
  'unlocked': owned && !_empty,
  'unlockedAtUtc': owned && !_empty
      ? '2026-10-${((i % 27) + 1).toString().padLeft(2, '0')}T12:00:00Z'
      : null,
  'currentValue': owned && !_empty ? 1 : 0,
  'targetValue': 1,
};

const _scm = [
  ('新春快乐', 'HOLIDAY', 'LEGENDARY', true),
  ('辞旧迎新', 'HOLIDAY', 'LEGENDARY', true),
  ('花灯初上', 'HOLIDAY', 'LEGENDARY', true),
  ('粽情端午', 'HOLIDAY', 'LEGENDARY', false),
  ('鹊桥相会', 'HOLIDAY', 'LEGENDARY', true),
  ('月圆人团圆', 'HOLIDAY', 'LEGENDARY', false),
  ('腊八寒冬', 'HOLIDAY', 'LEGENDARY', false),
  ('新年新气象', 'HOLIDAY', 'LEGENDARY', false),
  ('星际有情人', 'HOLIDAY', 'LEGENDARY', false),
  ('星际整蛊师', 'HOLIDAY', 'LEGENDARY', false),
  ('星际劳模', 'HOLIDAY', 'LEGENDARY', false),
  ('童心未泯', 'HOLIDAY', 'LEGENDARY', false),
  ('星际鬼才', 'HOLIDAY', 'LEGENDARY', false),
  ('星际圣诞', 'HOLIDAY', 'LEGENDARY', false),
  ('登高望远', 'HOLIDAY', 'LEGENDARY', false),
  ('国庆节', 'HOLIDAY', 'LEGENDARY', false),
  ('萌新启航', 'NORMAL', 'COMMON', true),
  ('中登', 'NORMAL', 'RARE', true),
  ('纵横星海', 'NORMAL', 'EPIC', false),
  ('攻略新手', 'NORMAL', 'COMMON', true),
  ('攻略达人', 'NORMAL', 'RARE', false),
  ('攻略大师', 'NORMAL', 'EPIC', false),
  ('初涉商海', 'NORMAL', 'COMMON', true),
  ('商业精英', 'NORMAL', 'RARE', true),
  ('商业大亨', 'NORMAL', 'EPIC', false),
  ('猎头帮', 'NORMAL', 'COMMON', true),
  ('猎头帮首脑', 'NORMAL', 'RARE', false),
  ('签到达人', 'SPECIAL', 'RARE', false),
  ('春节欢庆', 'EVENT_LIMITED', 'COMMON', false),
  ('春节精英', 'EVENT_LIMITED', 'RARE', false),
];

class _Scm implements AchievementCollectionPort {
  @override
  Future<AchievementCollection> read({required int generation}) {
    final items = [
      for (var i = 0; i < _scm.length; i++)
        _row(i + 1, _scm[i].$1, _scm[i].$2, _scm[i].$3, _scm[i].$4),
    ];
    Map<String, Object?> page(int offset) => {
      'schemaVersion': 1,
      'snapshotId': 'capture',
      'total': items.length,
      'offset': offset,
      'readAtUtc': '2026-11-24T00:00:00Z',
      'cachedAtUtc': null,
      'nextOffset': offset + 16 < items.length ? offset + 16 : null,
      'items': items.skip(offset).take(16).toList(),
    };
    return readScmAchievementPages(
      page(0),
      (offset, _) async => page(offset),
      generation: generation,
      cached: false,
    );
  }
}

Widget _app(
  ValueListenable<AccountProjection> account,
  AppearanceMode appearance, {
  bool journeyProgress = false,
}) {
  final page = AchievementsPage(
    account: account,
    port: _Own(journeyProgress: journeyProgress),
    scmPort: _Scm(),
  );
  return RepaintBoundary(
    key: const Key('redesign-capture'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(appearance),
        const Locale('zh', 'CN'),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: Scaffold(body: page),
    ),
  );
}

Future<void> _fonts(WidgetTester tester) => tester.runAsync(() async {
  for (final font in {
    'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
    'Saira': 'assets/fonts/Saira-VF.ttf',
    'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
    'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
    'Source Code Pro': 'assets/fonts/SourceCodeVF-Upright.ttf',
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
  }.entries) {
    await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
  }
});

Future<void> _art(WidgetTester tester) => tester.runAsync(() async {
  final context = tester.element(find.byType(AchievementsPage));
  for (final d in achievementCatalog) {
    for (final asset in {d.earnedAsset, d.lockedAsset}) {
      try {
        await precacheImage(AssetImage(asset), context);
      } catch (_) {}
    }
  }
});

Future<void> _shot(WidgetTester tester, String name) =>
    tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('redesign-capture')),
      );
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_dir).create(recursive: true);
      await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('capture achievements page placement (D207)', (tester) async {
    if (_dir.isEmpty) return;
    await _fonts(tester);
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // D207 placement: the same capture runs on integration ("now") and on the
    // placement branch ("new"), so the board can pair them.
    const prefix = String.fromEnvironment(
      'ACHIEVEMENT_CAPTURE_PREFIX',
      defaultValue: 'now',
    );

    if (_visual == 'hallprimary') {
      await _hallPrimaryShots(tester, account);
      return;
    }
    if (_visual == 'feedback1203') {
      await _feedbackShots(tester, account);
      return;
    }
    if (_visual == 'hall') {
      await _hallShots(tester, account);
      return;
    }
    for (final appearance in AppearanceMode.values) {
      for (final (width, height) in [
        (1440.0, 1100.0),
        (1100.0, 900.0),
        (420.0, 1600.0),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.physicalSize = Size(width, height);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(_app(account, appearance));
        await _settle(tester);
        await _art(tester);
        await _settle(tester);
        final tag =
            '${_empty ? 'empty-' : ''}${appearance.name}-${width.toInt()}';
        await _shot(tester, '$prefix-overview-$tag');
        await tester.dragFrom(
          Offset(width * 0.65, height * 0.6),
          Offset(0, -height * 0.85),
        );
        await _settle(tester);
        await _shot(tester, '$prefix-scrolled-$tag');
        await tester.dragFrom(
          Offset(width * 0.65, height * 0.3),
          Offset(0, height * 3),
        );
        await _settle(tester);
        // One category page: the hangar series (levels, progress, long text).
        final group = find.byKey(
          const Key('achievement-hall-group-bridge:hangar'),
        );
        if (group.evaluate().isNotEmpty) {
          await tester.tap(group);
          await _settle(tester);
          await _shot(tester, '$prefix-category-$tag');
        } else {
          final picker = find.byKey(const Key('achievement-group-control'));
          if (picker.evaluate().isNotEmpty) {
            await tester.tap(picker);
            await _settle(tester);
            final item = find.textContaining('机库').last;
            await tester.tap(item);
            await _settle(tester);
            await _shot(tester, '$prefix-category-$tag');
          }
        }
      }
    }
    expect(tester.takeException(), isNull);
  });
}

Future<void> _hallShots(
  WidgetTester tester,
  ValueListenable<AccountProjection> account,
) async {
  const height = 900.0;
  tester.view.physicalSize = const Size(1440, height);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    _app(account, AppearanceMode.dark, journeyProgress: true),
  );
  await _settle(tester);
  await _art(tester);
  await tester.tap(
    find.byKey(const Key('achievement-hall-group-bridge:journey')),
  );
  await _settle(tester);

  final panel = find.byKey(const Key('achievement-hall-panel'));
  // Earned and uncollected objects stay readable where the two sections meet.
  final hall = find.byType(AchievementHallView);
  final scroll = tester.widget<AchievementHallView>(hall).scrollController;
  final lastEarned = find.byKey(const Key('achievement-hall-item-first-entry'));
  final heading = find.text('未收入 · 3');
  final firstLocked = find.byKey(
    const Key('achievement-hall-locked-item-journey-stanton'),
  );
  expect(
    find.descendant(of: panel, matching: find.text('已收入 7 / 10')),
    findsOneWidget,
  );
  final offset = tester.getCenter(firstLocked).dy - height * .88;
  scroll.jumpTo(offset.clamp(0.0, scroll.position.maxScrollExtent));
  await _settle(tester);
  expect(lastEarned.hitTestable(), findsOneWidget);
  expect(heading.hitTestable(), findsOneWidget);
  expect(firstLocked.hitTestable(), findsOneWidget);
  expect(tester.takeException(), isNull);
  await _shot(tester, 'new-hall-journey-dark-1440-boundary');
  scroll.jumpTo(0);
  await _settle(tester);

  for (final (name, group, count) in [
    ('journey', 'bridge:journey', '7 / 10'),
    ('hangar', 'bridge:hangar', '3 / 3'),
    ('special', 'scm:scm-SPECIAL', '0 / 1'),
  ]) {
    final card = find.byKey(Key('achievement-hall-group-$group'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await _settle(tester);
    expect(
      find.descendant(of: panel, matching: find.text('已收入 $count')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _shot(tester, 'new-hall-$name-dark-1440');
  }

  tester.view.physicalSize = const Size(820, height);
  await _settle(tester);
  final journey = find.byKey(
    const Key('achievement-hall-group-bridge:journey'),
  );
  await tester.ensureVisible(journey);
  await tester.tap(journey);
  await _settle(tester);
  final semantics = tester.ensureSemantics();
  expect(tester.getSemantics(journey), isSemantics(isSelected: true));
  semantics.dispose();
  expect(tester.takeException(), isNull);
  await _shot(tester, 'new-hall-journey-dark-820');
}

// 12-03 tester feedback #12 (no clipped frame after a click) and #13 (sort
// order uses the shared segmented control).
Future<void> _feedbackShots(
  WidgetTester tester,
  ValueListenable<AccountProjection> account,
) async {
  for (final appearance in [AppearanceMode.dark, AppearanceMode.light]) {
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(_app(account, appearance));
    await _settle(tester);
    await _art(tester);
    await _settle(tester);
    final tag = appearance.name;
    await _shot(tester, 'fb1203-overview-$tag');
    // The locked list shows the bordered cards the tester clicked.
    await tester.tap(
      find.byKey(const Key('achievement-hall-group-scm:scm-NORMAL')),
    );
    await _settle(tester);
    await _shot(tester, 'fb1203-category-$tag');
    await tester.tap(hallCard(hallCardIds().last));
    await _settle(tester);
    tester.state<NavigatorState>(find.byType(Navigator).last).pop();
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await _shot(tester, 'fb1203-after-click-$tag');
    await chooseHallOption(tester, 'achievement-hall-sort', '最近获得');
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await _shot(tester, 'fb1203-sort-recent-$tag');
  }
}

// Preview 12-03: the hall is the main page; the list is a view switch.
Future<void> _hallPrimaryShots(
  WidgetTester tester,
  ValueListenable<AccountProjection> account,
) async {
  for (final appearance in [AppearanceMode.dark, AppearanceMode.light]) {
    for (final (width, height) in [(1440.0, 1000.0), (820.0, 1100.0)]) {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(_app(account, appearance, journeyProgress: true));
      await _settle(tester);
      await _art(tester);
      await _settle(tester);
      final tag = '${appearance.name}-${width.toInt()}';
      await _shot(tester, 'hallprimary-default-$tag');
      if (width == 1440) {
        await chooseHallOption(tester, 'achievement-hall-filter', '尚未收藏');
        await _settle(tester);
        await _shot(tester, 'hallprimary-filter-locked-$tag');
        await chooseHallOption(tester, 'achievement-hall-filter', '全部');
        await _settle(tester);
        await chooseHallOption(tester, 'achievement-hall-sort', '稀有度');
        await _settle(tester);
        await _shot(tester, 'hallprimary-rarity-$tag');
        await tester.enterText(
          find.byKey(const Key('achievement-hall-search')),
          '机库',
        );
        await _settle(tester);
        await _shot(tester, 'hallprimary-search-$tag');
        await tester.enterText(
          find.byKey(const Key('achievement-hall-search')),
          '',
        );
        await _settle(tester);
      }
      await _shot(tester, 'hallprimary-list-$tag');
      expect(tester.takeException(), isNull);
    }
  }
}
