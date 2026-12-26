import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_object.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';

import '../../support/decoration_clearance.dart';

void main() {
  testWidgets('unlocked quantum frame leaves the art clear', (tester) async {
    const art = SizedBox.expand();
    for (final light in [false, true]) {
      for (final highlighted in [false, true]) {
        await tester.pumpWidget(
          Center(
            child: SizedBox(
              width: 120,
              height: 96,
              child: AchievementHallObject(
                highlighted: highlighted,
                quality: AchievementQuality.red,
                lightBackground: light,
                art: art,
              ),
            ),
          ),
        );
        expectGradientFrameDecorationClearance(
          tester,
          frame: find.descendant(
            of: find.byType(AchievementHallObject),
            matching: find.byType(CustomPaint),
          ),
          art: find.byWidget(art),
          borderWidth: AchievementHallObject.borderWidth,
        );
      }
    }
  });
}
