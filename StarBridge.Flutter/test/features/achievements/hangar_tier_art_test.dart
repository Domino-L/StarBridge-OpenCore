import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';
import 'package:starbridge_flutter/features/achievements/achievement_entry.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    const Locale('en'),
  ),
  home: Scaffold(body: child),
);

String _loaded(WidgetTester tester, Finder art) {
  final image = tester.widget<Image>(
    find.descendant(of: art, matching: find.byType(Image)),
  );
  return (image.image as AssetImage).assetName;
}

void main() {
  final hangar = achievementCatalog.where((d) => d.groupId == 'hangar');
  test(
    'catalog has 15 hangar levels with localized names and fixed targets',
    () {
      expect(hangar, hasLength(15));
      for (final (series, targets, names) in [
        ('home', [1, 3, 5, 10, 20], ['舰队成军', '艦隊成軍', 'Fleet Builder']),
        (
          'collection',
          [3, 5, 8, 12, 20],
          ['型号收藏家', '型號收藏家', 'Model Collector'],
        ),
        ('paths', [2, 3, 4, 5, 6], ['全能机库', '全能機庫', 'Every Role Covered']),
      ]) {
        final levels = hangar.where((d) => d.seriesId == 'hangar-$series');
        expect(levels.map((d) => d.target), targets);
        for (final (index, d) in levels.indexed) {
          expect(d.level, index + 1);
          expect(d.id, 'hangar-$series-${index + 1}');
          for (final (language, name) in names.indexed) {
            final locale = const [
              Locale('zh', 'CN'),
              Locale('zh', 'TW'),
              Locale('en'),
            ][language];
            expect(
              d.localizedName(AppStrings.resolve(locale).text),
              '$name · ${const ['I', 'II', 'III', 'IV', 'V'][index]}',
            );
          }
        }
      }
    },
  );

  test('shared progress only highlights the next unearned level', () {
    final when = DateTime.utc(2026, 11, 8);
    final collection = AchievementCollection(
      generation: 1,
      status: AchievementCollectionStatus.ready,
      earnedAt: {'hangar-collection-1': when, 'hangar-collection-2': when},
      progress: {'hangar-collection': 6},
    );
    final levels = [
      for (final d in hangar)
        if (d.seriesId == 'hangar-collection')
          AchievementPresentation(
            d,
            collection,
            AppStrings.resolve(const Locale('en')),
          ),
    ];
    expect(levels.where((p) => p.earned).map((p) => p.definition.level), [
      1,
      2,
    ]);
    expect(levels[2].progressText, '6 / 8');
    expect(levels[2].condition, contains('8'));
    expect(levels.where((p) => p.nearTarget).map((p) => p.definition.id), [
      'hangar-collection-3',
    ]);
    // IV and V keep their requirement but never show the shared count.
    for (final later in levels.skip(3)) {
      expect(later.fraction, isNull, reason: later.definition.id);
      expect(later.progressText, isNull, reason: later.definition.id);
      expect(later.inProgress, isFalse, reason: later.definition.id);
      expect(later.condition, isNotEmpty);
    }
    expect(levels.where((p) => p.inProgress).map((p) => p.definition.id), [
      'hangar-collection-3',
    ]);
    expect(levels.map((p) => achievementTotalPoints(p.definition)), [
      250,
      250,
      600,
      600,
      1500,
    ]);
    expect(
      hangar.map(achievementTotalPoints).reduce((a, b) => a + b),
      9600,
    ); // 舰队成军 III is cyan (11-30)
  });

  // User 11-28 (D404 甲): a level not yet earned shows its own art in neutral
  // gray, the same rule as the journey and contract pairs.
  test('each tier selects its own earned art and its own locked art', () {
    for (final d in hangar) {
      final prefix = d.seriesId!.replaceFirst('hangar-', '');
      for (final (size, dpr, resolution) in [
        (42.0, 1.0, 192),
        (64.0, 3.0, 192),
        (96.0, 3.0, 512),
        (240.0, 1.0, 512),
      ]) {
        for (final earned in [false, true]) {
          final tier = earned ? '${d.level}' : '${d.level}-locked';
          expect(
            d.artAsset(
              earned: earned,
              logicalSize: size,
              devicePixelRatio: dpr,
            ),
            'assets/achievements/$prefix-$tier-$resolution.webp',
          );
        }
      }
    }
  });

  test('art falls back to the list asset when no detail image is defined', () {
    for (final d in achievementCatalog.where((d) => d.seriesId == null)) {
      for (final earned in [false, true]) {
        for (final size in [64.0, 240.0]) {
          final list = earned ? d.earnedAsset : d.lockedAsset;
          final detail = earned ? d.earnedDetailAsset : d.lockedDetailAsset;
          expect(
            d.artAsset(earned: earned, logicalSize: size, devicePixelRatio: 1),
            size <= 192 ? list : detail ?? list,
          );
        }
      }
    }
  });

  test(
    'all 54 local assets decode at their stated transparent square size',
    () async {
      for (final prefix in ['home', 'collection', 'paths']) {
        for (final tier in ['1', '2', '3', '4', '5', 'locked']) {
          for (final (suffix, size) in [
            ('-192.webp', 192),
            ('-512.webp', 512),
            ('.png', 192),
          ]) {
            final asset = 'assets/achievements/$prefix-$tier$suffix';
            expect(File(asset).existsSync(), isTrue, reason: asset);
            final bytes = await rootBundle.load(asset);
            final codec = await ui.instantiateImageCodec(
              bytes.buffer.asUint8List(
                bytes.offsetInBytes,
                bytes.lengthInBytes,
              ),
            );
            final frame = await codec.getNextFrame();
            expect(
              (frame.image.width, frame.image.height),
              (size, size),
              reason: asset,
            );
            final pixels = (await frame.image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!.buffer.asUint8List();
            expect(pixels[3], 0, reason: '$asset transparent corner');
            expect([
              for (var i = 3; i < pixels.length; i += 4) pixels[i],
            ], contains(255));
            if (tier == 'locked') {
              var neutral = true;
              for (var i = 0; i < pixels.length; i += 4) {
                if (pixels[i] != pixels[i + 1] || pixels[i] != pixels[i + 2]) {
                  neutral = false;
                  break;
                }
              }
              expect(neutral, isTrue, reason: '$asset neutral gray');
            }
            frame.image.dispose();
            codec.dispose();
          }
        }
      }
    },
    skip: const bool.fromEnvironment('STARBRIDGE_PUBLIC_SOURCE'),
  );

  test(
    'each level locked art is the neutral gray of its own earned art',
    () async {
      Future<(int, int, Uint8List)> decode(String asset) async {
        final bytes = await rootBundle.load(asset);
        final codec = await ui.instantiateImageCodec(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
        final frame = await codec.getNextFrame();
        final image = frame.image;
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        final result = (image.width, image.height, pixels);
        image.dispose();
        codec.dispose();
        return result;
      }

      for (final d in hangar) {
        final prefix = d.seriesId!.replaceFirst('hangar-', '');
        for (final size in [192, 512]) {
          final earned = await decode(
            'assets/achievements/$prefix-${d.level}-$size.webp',
          );
          final locked = await decode(
            'assets/achievements/$prefix-${d.level}-locked-$size.webp',
          );
          final reason = '$prefix-${d.level}-locked-$size';
          expect((locked.$1, locked.$2), (size, size), reason: reason);
          final e = earned.$3, l = locked.$3;
          expect(l.length, e.length, reason: reason);
          for (var i = 0; i < l.length; i += 4) {
            if (l[i] != l[i + 1] || l[i] != l[i + 2] || l[i + 3] != e[i + 3]) {
              fail('$reason pixel ${i ~/ 4}: not gray or alpha differs');
            }
          }
        }
      }
    },
    skip: const bool.fromEnvironment('STARBRIDGE_PUBLIC_SOURCE'),
  );

  testWidgets('entries load the individual award art in row and wall layouts', (
    tester,
  ) async {
    final d = hangar.firstWhere((d) => d.id == 'hangar-home-3');
    final collection = AchievementCollection(
      generation: 1,
      status: AchievementCollectionStatus.ready,
      earnedAt: {d.id: DateTime.utc(2026, 11, 8)},
    );
    final focus = FocusNode();
    addTearDown(focus.dispose);
    for (final wall in [false, true]) {
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 240,
            child: AchievementEntry(
              definition: d,
              collection: collection,
              focusNode: focus,
              onPressed: () {},
              wall: wall,
            ),
          ),
        ),
      );
      await tester
          .pumpAndSettle(); // localization delegate loads asynchronously
      expect(
        tester
            .widget<AchievementArt>(find.byType(AchievementArt))
            .definition
            .id,
        d.id,
      );
      // The asset actually loaded, not just the widget argument.
      expect(
        _loaded(tester, find.byType(AchievementArt)),
        startsWith('assets/achievements/home-3-'),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'detail highlights the current level and marks earned positions',
    (tester) async {
      final d = hangar.firstWhere((d) => d.id == 'hangar-home-3');
      await tester.pumpWidget(
        _app(
          AchievementDetail(
            definition: d,
            collection: AchievementCollection(
              generation: 1,
              status: AchievementCollectionStatus.ready,
              earnedAt: {
                for (var rank = 1; rank <= 3; rank++)
                  'hangar-home-$rank': DateTime.utc(2026, 11, 8),
              },
            ),
          ),
        ),
      );
      await tester
          .pumpAndSettle(); // localization delegate loads asynchronously
      expect(find.text('Series position'), findsOneWidget);
      for (var level = 1; level <= 5; level++) {
        final chip = find.byKey(
          Key('achievement-series-position-hangar-home-$level'),
        );
        final semantics = tester.widget<Semantics>(
          find.ancestor(of: chip, matching: find.byType(Semantics)).first,
        );
        expect(semantics.properties.selected, level == 3);
        expect(
          semantics.properties.label!.contains(
            AppStrings.resolve(const Locale('en')).text('achievements.earned'),
          ),
          level <= 3,
        );
      }
      expect(_loaded(tester, find.byType(AchievementArt)), contains('home-3-'));
      expect(tester.takeException(), isNull);
    },
  );
}
