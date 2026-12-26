import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/achievement_hall_palette.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_object.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + .05;
  final y = b.computeLuminance() + .05;
  return x > y ? x / y : y / x;
}

void main() {
  test('locked quantum gradient and flat fallback keep 4.5:1 on both themes', () {
    for (final light in [false, true]) {
      final palette = AchievementHallPalette(light: light);
      final stops = light
          ? AchievementHallPalette.quantumLockedFrameOnLight
          : AchievementHallPalette.quantumLockedFrame;
      final flat = AchievementHallObject(
        highlighted: false,
        quality: AchievementQuality.red,
        lightBackground: light,
        art: const SizedBox(),
        locked: true,
      ).borderColor;
      for (final color in [...stops, flat]) {
        for (final background in [palette.sky, palette.horizon]) {
          expect(_contrast(color, background), greaterThanOrEqualTo(4.5));
        }
      }
    }
  });

  testWidgets('locked quantum card paints without error on both themes', (
    tester,
  ) async {
    for (final light in [false, true]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 120,
            height: 120,
            child: AchievementHallObject(
              highlighted: !light,
              quality: AchievementQuality.red,
              lightBackground: light,
              art: const SizedBox.expand(),
              locked: true,
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });
}
