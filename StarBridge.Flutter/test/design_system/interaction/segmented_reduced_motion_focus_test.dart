import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';

import 'interaction_batch3ct_geometry_test.dart' show pixels;

void main() {
  testWidgets(
    'reduced-motion native segment clears keyboard focus in one frame',
    (t) async {
      final boundary = GlobalKey();
      final before = FocusNode();
      final after = FocusNode();
      addTearDown(before.dispose);
      addTearDown(after.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StarBridgeInteractionConfiguration(
              suite: InteractionSuite.standard,
              reduceMotion: true,
              child: Column(
                children: [
                  Focus(
                    focusNode: before,
                    autofocus: true,
                    child: const Text('Before'),
                  ),
                  RepaintBoundary(
                    key: boundary,
                    child: StarBridgeSegmentedControl<int>(
                      segments: const [
                        StarBridgeSegment(value: 0, label: 'Available'),
                        StarBridgeSegment(
                          value: 1,
                          label: 'Unavailable',
                          enabled: false,
                        ),
                      ],
                      value: 0,
                      onChanged: (_) {},
                    ),
                  ),
                  Focus(focusNode: after, child: const Text('After')),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(before.hasPrimaryFocus, isTrue);
      final unfocused = await pixels(t, boundary);
      final segment = t.element(find.text('Available'));

      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(Focus.of(segment).hasPrimaryFocus, isTrue);
      expect(await pixels(t, boundary), isNot(orderedEquals(unfocused)));

      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(after.hasPrimaryFocus, isTrue);
      expect(t.hasRunningAnimations, isFalse);
      final firstFrame = await pixels(t, boundary);
      expect(firstFrame, orderedEquals(unfocused));

      await t.pump(const Duration(milliseconds: 200));
      expect(await pixels(t, boundary), orderedEquals(firstFrame));
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
