// A clicked slider keeps focus; its engaged face (value indicator) must not
// stay on after the pointer leaves. Only keyboard focus keeps it engaged.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_native_slider_frame.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_slider.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  testWidgets(
    'slider engaged face follows keyboard focus, not a click',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      var value = 0.5;
      await tester.pumpWidget(
        scopedApp(
          StatefulBuilder(
            builder: (context, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 300,
                  child: StarBridgeSlider(
                    controlKey: const Key('slider'),
                    value: value,
                    divisions: 10,
                    onChanged: (v) => setState(() => value = v),
                  ),
                ),
                const SizedBox(key: Key('away'), width: 40, height: 40),
              ],
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      bool engaged() => tester
          .widget<StarBridgeNativeSliderFrame>(
            find.byType(StarBridgeNativeSliderFrame),
          )
          .engaged;

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final slider = tester.getCenter(find.byKey(const Key('slider')));
      await mouse.addPointer(location: slider);
      addTearDown(mouse.removePointer);
      await mouse.down(slider);
      await mouse.up();
      await mouse.moveTo(tester.getCenter(find.byKey(const Key('away'))));
      await tester.pumpAndSettle();
      expect(engaged(), isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.alt);
      await tester.pumpAndSettle();
      expect(engaged(), isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(engaged(), isTrue);
    },
  );
}
