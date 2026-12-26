import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/achievement_hall_palette.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_object.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';

import '../../_support/restricted_files.dart';

/// User, D1903: a hidden achievement gives no clue, and its frame follows its tier.
void main() {
  final hidden = [
    for (final d in achievementCatalog)
      if (d.hidden && d.source == AchievementSource.bridge) d,
  ];

  test('every hidden achievement says the same words until it is earned', () {
    expect(hidden, isNotEmpty);
    for (final locale in AppStrings.supportedLocales) {
      final strings = AppStrings.resolve(locale);
      for (final d in hidden) {
        final p = AchievementPresentation(
          d,
          AchievementCollection(
            generation: 1,
            status: AchievementCollectionStatus.ready,
            earnedAt: const {},
            progress: const {},
          ),
          strings,
        );
        expect(p.name, strings.text('achievements.hidden'), reason: d.id);
        expect(
          p.condition,
          strings.text('achievements.hiddenCondition'),
          reason: d.id,
        );
        expect(p.conditionNote, isNull, reason: d.id);
        expect(p.note, isNull, reason: d.id);
        expect(p.memory, isEmpty, reason: d.id);
        expect(p.progressText, isNull, reason: d.id);
      }
    }
  });

  testWidgets('in the detail only a hidden SCM icon is darkened', (
    tester,
  ) async {
    const scm = AchievementDefinition(
      id: 'scm-hidden-test',
      source: AchievementSource.scm,
      groupId: 'scm-HIDDEN',
      groupNameKey: 'achievements.group.collection',
      hidden: true,
      nameKey: 'achievements.hidden',
      conditionKey: 'achievements.hiddenCondition',
      memoryKey: 'achievements.hiddenCondition',
      earnedAsset: '',
      lockedAsset: '',
    );
    const locale = Locale('zh', 'CN');
    for (final d in [scm, hidden.first]) {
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
          home: Scaffold(
            body: AchievementDetail(
              definition: d,
              collection: AchievementCollection(
                generation: 1,
                status: AchievementCollectionStatus.ready,
                earnedAt: const {},
                progress: const {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('achievement-detail-dark-icon')),
        d == scm ? findsOneWidget : findsNothing,
        reason: d.id,
      );
    }
  });

  restrictedTestWidgets('the frame in every hidden picture has the colour of its tier', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (final d in hidden) {
        for (final size in [192, 512]) {
          final path = d.artAsset(
            earned: false,
            logicalSize: size.toDouble(),
            devicePixelRatio: 1,
          );
          final codec = await ui.instantiateImageCodec(
            File(path).readAsBytesSync(),
          );
          final image = (await codec.getNextFrame()).image;
          final data = (await image.toByteData())!;
          // On the left side of the frame, away from corners and screws.
          final collection = d.groupId == 'collection';
          final x = (image.width * (collection ? .066 : .0265)).round();
          final y = (image.height * (collection ? .25 : .5)).round();
          final at = (y * image.width + x) * 4;
          final expected = _frame(
            achievementQuality(d),
            (x / (image.width - 1) + y / (image.height - 1)) / 2,
          );
          for (final (i, channel) in [
            expected.r,
            expected.g,
            expected.b,
          ].indexed) {
            expect(
              data.getUint8(at + i),
              closeTo(channel * 255 * .82, 14),
              reason: '$path channel $i',
            );
          }
          image.dispose();
          codec.dispose();
        }
      }
    });
  }, kind: 'media', path: hidden.first.artAsset(earned: false, logicalSize: 192, devicePixelRatio: 1));
}

Color _frame(AchievementQuality quality, double at) {
  if (quality != AchievementQuality.red) {
    return const AchievementHallPalette(
      light: false,
    ).lockedQualityEdge(AchievementHallObject.finishFor(quality), hover: true);
  }
  const colors = AchievementHallPalette.quantumLockedFrame;
  return at < .5
      ? Color.lerp(colors[0], colors[1], at * 2)!
      : Color.lerp(colors[1], colors[2], at * 2 - 1)!;
}
