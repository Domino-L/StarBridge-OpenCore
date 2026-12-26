import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_view.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';
import 'package:starbridge_flutter/features/achievements/achievement_entry.dart';
import 'package:starbridge_flutter/features/achievements/achievement_extras.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';
import 'package:starbridge_flutter/features/achievements/achievement_sources.dart';
import 'package:starbridge_flutter/features/achievements/bridge_achievement_collection.dart';

import 'achievement_hall_test_helpers.dart';

final _contracts = achievementCatalog
    .where((d) => d.groupId == 'contract')
    .toList();
const _veterans = {
  'contract-tsg-veteran',
  'contract-hyperion-veteran',
  'contract-orison-veteran',
};
const _totals = {
  'contract-total-10': 10,
  'contract-total-50': 50,
  'contract-total-100': 100,
  'contract-total-500': 500,
};
final _at = DateTime.utc(2026, 11, 3);

AchievementCollection _collection(bool earned) => AchievementCollection(
  generation: 1,
  status: AchievementCollectionStatus.ready,
  earnedAt: earned ? {for (final d in _contracts) d.id: _at} : {},
  progress: const {},
  contractRecords: earned
      ? {
          for (final d in _contracts)
            d.id: const ContractRecordText(
              '本机合约记录',
              '本機合約記錄',
              'Local contract record',
            ),
        }
      : const {},
);

Widget _app(Locale locale, Widget child) => MaterialApp(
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
  home: Scaffold(body: child),
);

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _fullText(WidgetTester tester, String value) {
  final finder = find.text(value);
  expect(finder, findsOneWidget);
  final text = tester.widget<Text>(finder);
  expect(text.maxLines, isNull);
  expect(text.overflow, isNot(TextOverflow.ellipsis));
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  expect(paragraph.didExceedMaxLines, isFalse);
}

void main() {
  test('contract awards follow Journey in their exact order', () {
    expect(achievementCatalog.map((d) => d.groupId).toSet().toList(), [
      'journey',
      'contract',
      'flight-school',
      'hangar',
      'adventures',
      'collection',
    ]);
    expect(_contracts.map((d) => d.id), [
      'contract-first',
      ..._totals.keys,
      'contract-tsg-lead',
      'contract-tsg-complete',
      'contract-tsg-swift',
      'contract-tsg-deathless',
      'contract-tsg-veteran',
      'contract-hyperion-open',
      'contract-hyperion-lead',
      'contract-hyperion-deathless',
      'contract-hyperion-swift',
      'contract-hyperion-veteran',
      'contract-orison-complete',
      'contract-orison-deathless',
      'contract-orison-swift',
      'contract-orison-veteran',
    ]);
    final strings = AppStrings.resolve(const Locale('zh', 'CN'));
    expect(
      _contracts
          .where((d) => _totals.containsKey(d.id))
          .map(achievementTotalPoints),
      [250, 600, 1500, 1500],
    );
    expect(_contracts.map((d) => strings.text(d.nameKey)), [
      '开张大吉',
      '熟门熟路',
      '接单能手',
      '靠谱承包人',
      '金牌承包人',
      '打击群·领队',
      '打击群·凯旋',
      '打击群·闪击',
      '打击群·不灭',
      '打击群·老兵',
      '海伯利安·启封',
      '海伯利安·主事',
      '海伯利安·无损',
      '海伯利安·疾行',
      '海伯利安·老手',
      '奥里森之围·解围',
      '奥里森之围·屹立',
      '奥里森之围·驰援',
      '奥里森之围·守望者',
    ]);
    final orison = _contracts.where((d) => d.id.startsWith('contract-orison-'));
    expect(orison.map(achievementTotalPoints), [600, 1500, 1500, 1500]);
    for (final d in orison) {
      expect(d.earnedDetailAsset, 'assets/achievements/${d.id}-earned-512.webp');
      expect(d.lockedDetailAsset, 'assets/achievements/${d.id}-locked-512.webp');
    }
    for (final d in _contracts) {
      expect(d.groupNameKey, 'achievements.group.contract');
      expect(d.source, AchievementSource.bridge);
      expect(d.seriesId, isNull);
      expect(d.target, _veterans.contains(d.id) ? 5 : _totals[d.id]);
      expect(d.metricKey, isNull);
      expect(d.unitKey, isNull);
      // 11-05: TSG four have their own art pair; 11-07: contract-first too.
      expect(d.earnedAsset, 'assets/achievements/${d.id}-earned-192.webp');
      expect(d.lockedAsset, 'assets/achievements/${d.id}-locked-192.webp');
    }
  });

  test('non-counting awards need confirmed receipts and have no progress', () {
    final strings = AppStrings.resolve(const Locale('zh', 'CN'));
    for (final d in _contracts) {
      if (d.target != null) continue;
      for (final earned in [false, true]) {
        final p = AchievementPresentation(d, _collection(earned), strings);
        expect(p.earned, earned);
        expect(p.name, strings.text(d.nameKey));
        expect(p.progressText, isNull);
        expect(p.fraction, isNull);
        expect(p.definition.target, isNull);
      }
      final unknown = AchievementPresentation(
        d,
        AchievementCollection(
          generation: 1,
          status: AchievementCollectionStatus.ready,
          earnedAt: {d.id: _at},
          unknownIds: {d.id},
        ),
        strings,
      );
      expect(unknown.earned, isFalse);
      expect(unknown.status, isNull);
    }
  });

  test('total progress is optional, capped, and independent of grants', () {
    final strings = AppStrings.resolve(const Locale('zh', 'CN'));
    final old = BridgeAchievementCollection.parseCollection({
      'earnedAt': {'contract-first': _at.toIso8601String()},
    }, 1);
    expect(old.isEarned('contract-first'), isTrue);
    for (final d in _contracts.where((d) => _totals.containsKey(d.id))) {
      final target = _totals[d.id]!;
      final pending = AchievementPresentation(d, old, strings);
      expect(pending.fraction, isNull);
      expect(
        pending.progressText,
        strings.text('achievements.progressPending'),
      );
      for (final n in [0, 7, target, 20000]) {
        final bridge = BridgeAchievementCollection.parseCollection({
          'earnedAt': {if (n > target) d.id: _at.toIso8601String()},
          'completedContracts': n,
          'rarity': {
            'schemaVersion': 1,
            'windowDays': 30,
            'activeAccounts': 100,
            'computedAt': _at.toIso8601String(),
            'percentages': {d.id: 150},
            'tiers': {d.id: 'rare'},
          },
        }, 1);
        final combined = combineAchievementSources(
          bridge,
          _collection(false),
          achievementCatalog,
        );
        final item = AchievementPresentation(d, combined, strings);
        expect(item.earned, n > target);
        expect(item.percentageFor(), 150);
        expect(item.rarityLabelFor(), isNotNull);
        expect(item.progressText, '${n.clamp(0, target)} / $target');
        expect(item.fraction, n.clamp(0, target) / target);
        expect(
          d.earnedDetailAsset,
          'assets/achievements/${d.id}-earned-512.webp',
        );
        expect(
          d.lockedDetailAsset,
          'assets/achievements/${d.id}-locked-512.webp',
        );
      }
    }
    for (final invalid in [-1, 1.5, '10']) {
      expect(
        BridgeAchievementCollection.parseCollection({
          'earnedAt': {},
          'completedContracts': invalid,
        }, 1).isReady,
        isFalse,
      );
    }
  });

  testWidgets('total detail distinguishes missing, zero and earned counts', (
    tester,
  ) async {
    const locale = Locale('zh', 'CN');
    final strings = AppStrings.resolve(locale);
    final d = _contracts.firstWhere((d) => d.id == 'contract-total-50');
    for (final n in [null, 0, 20, 55]) {
      final collection = BridgeAchievementCollection.parseCollection({
        'earnedAt': {if (n == 55) d.id: _at.toIso8601String()},
        'completedContracts': ?n,
      }, 1);
      await tester.pumpWidget(
        _app(locale, AchievementDetail(definition: d, collection: collection)),
      );
      await tester.pumpAndSettle();
      final bar = find.byType(LinearProgressIndicator);
      if (n == null) {
        expect(
          find.text(strings.text('achievements.progressPending')),
          findsOneWidget,
        );
        expect(find.text('0 / 50'), findsNothing);
        expect(bar, findsNothing);
      } else {
        expect(find.text('${n.clamp(0, 50)} / 50'), findsOneWidget);
        expect(
          tester.widget<LinearProgressIndicator>(bar).value,
          n.clamp(0, 50) / 50,
        );
      }
    }
  });

  test('bridge reads contract awards and all veteran counts with existing progress', () {
    final payload = <String, Object?>{
      'earnedAt': {for (final d in _contracts) d.id: _at.toIso8601String()},
      'progress': {
        'hangar-home': 1,
        'hangar-collection': 3,
        'hangar-paths': 2,
        'journey-stanton': 2,
        for (final id in _veterans) id: 3,
      },
    };
    final collection = BridgeAchievementCollection.parseCollection(payload, 1);
    expect(collection.status, AchievementCollectionStatus.ready);
    expect(collection.earnedAt.keys, _contracts.map((d) => d.id));
    for (final d in _contracts) {
      expect(collection.isEarned(d.id), isTrue);
      if (_veterans.contains(d.id)) {
        final locked = BridgeAchievementCollection.parseCollection({
          'earnedAt': <String, String>{},
          'progress': {d.id: 3},
        }, 1);
        final p = AchievementPresentation(
          d,
          locked,
          AppStrings.resolve(const Locale('zh', 'CN')),
        );
        expect(p.earned, isFalse);
        expect(p.progressText, '3 / 5');
        expect(p.fraction, 0.6);
        expect(collection.progressFor(d.id), 3);
        continue;
      }
      expect(
        BridgeAchievementCollection.parseCollection({
          ...payload,
          'progress': {d.id: 1},
        }, 1).status,
        AchievementCollectionStatus.unavailable,
      );
    }
  });

  for (final locale in AppStrings.supportedLocales) {
    final strings = AppStrings.resolve(locale);
    test(
      '$locale has complete contract copy and resolves the minute parameter',
      () {
        expect(
          strings.text('achievements.group.contract'),
          switch (locale.countryCode) {
            'CN' => '合约',
            'TW' => '合約',
            _ => 'Contracts',
          },
        );
        for (final d in _contracts) {
          for (final key in [d.nameKey, d.conditionKey, ?d.noteKey]) {
            final value = strings.text(key);
            expect(value, isNot(key));
            expect(value, isNotEmpty);
            expect(value, isNot(contains('TODO')));
            expect(value, isNot(contains('待确认')));
            expect(value, isNot(contains('\uFFFD')));
          }
          final p = AchievementPresentation(d, _collection(false), strings);
          expect(p.condition, isNot(contains('{')));
          if (d.id.startsWith('contract-orison-')) {
            if (locale.languageCode == 'en') {
              expect(p.name, startsWith('Siege of Orison: '));
            } else {
              expect(p.name, contains('·'));
              expect(p.name + p.condition, isNot(matches(RegExp('[a-zA-Z]'))));
            }
            if (d.id == 'contract-orison-swift') {
              expect(p.condition, contains('90'));
            }
            continue;
          }
          if (d.id != 'contract-first' &&
              !_totals.containsKey(d.id) &&
              (!_veterans.contains(d.id) &&
                      !d.id.startsWith('contract-hyperion-') ||
                  locale.languageCode != 'en')) {
            expect(p.name, contains('\u00B7'));
          }
        }
        final swift = _contracts.firstWhere(
          (d) => d.id == 'contract-tsg-swift',
        );
        expect(strings.text(swift.conditionKey), contains('{minutes}'));
        expect(
          AchievementPresentation(swift, _collection(false), strings).condition,
          contains('90'),
        );
      },
    );

    testWidgets(
      '$locale shows the contract category after Journey without SCM',
      (tester) async {
        _size(tester, const Size(1200, 900));
        final scroll = ScrollController();
        final focus = {for (final d in achievementCatalog) d.id: FocusNode()};
        addTearDown(scroll.dispose);
        addTearDown(() {
          for (final node in focus.values) {
            node.dispose();
          }
        });
        await tester.pumpWidget(
          _app(
            locale,
            AchievementHallView(
              catalog: achievementCatalog,
              collection: _collection(false),
              scrollController: scroll,
              focusNodes: focus,
              onInspect: (_, _) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final journey = find.byKey(
          const Key('achievement-hall-group-bridge:journey'),
        );
        final contract = find.byKey(
          const Key('achievement-hall-group-bridge:contract'),
        );
        final hangar = find.byKey(
          const Key('achievement-hall-group-bridge:hangar'),
        );
        expect(journey, findsOneWidget);
        expect(contract, findsOneWidget);
        expect(hangar, findsOneWidget);
        expect(
          tester.getTopLeft(journey).dy,
          lessThan(tester.getTopLeft(contract).dy),
        );
        expect(
          tester.getTopLeft(contract).dy,
          lessThan(tester.getTopLeft(hangar).dy),
        );
        await tester.tap(contract);
        await tester.pumpAndSettle();
        await chooseHallOption(
          tester,
          'achievement-hall-sort',
          strings.text('achievements.catalogOrder'),
        );
        expect(await allHallCardIds(tester), _contracts.map((d) => d.id));
        // The hall keeps card copy compact; the detail-fit tests below
        // verify the full contract note and requirements.
        expect(tester.takeException(), isNull);
      },
    );

    for (final earned in [false, true]) {
      testWidgets(
        '$locale contract entry and detail fit 320 px, earned=$earned',
        (tester) async {
          _size(tester, const Size(320, 700));
          final focus = FocusNode();
          addTearDown(focus.dispose);
          for (final d in _contracts) {
            final collection = _collection(earned);
            final p = AchievementPresentation(d, collection, strings);
            await tester.pumpWidget(
              _app(
                locale,
                SingleChildScrollView(
                  child: AchievementEntry(
                    key: ValueKey(d.id),
                    definition: d,
                    collection: collection,
                    focusNode: focus,
                    onPressed: () {},
                    wall: earned,
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            _fullText(tester, p.name);
            _fullText(tester, earned ? p.memory : p.condition);
            expect(
              tester.widget<AchievementArt>(find.byType(AchievementArt)).earned,
              earned,
            );
            if (p.note case final note?) {
              _fullText(tester, note);
            }
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(
              _app(
                locale,
                AchievementDetail(
                  key: ValueKey('detail-${d.id}'),
                  definition: d,
                  collection: collection,
                ),
              ),
            );
            await tester.pumpAndSettle();
            _fullText(tester, p.name);
            _fullText(tester, p.condition);
            expect(
              find.text(
                strings.text(
                  earned ? 'achievements.earned' : 'achievements.locked',
                ),
              ),
              findsOneWidget,
            );
            if (earned) {
              _fullText(tester, p.memory);
            }
            if (p.note case final note?) {
              _fullText(tester, note);
            }
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }
}
