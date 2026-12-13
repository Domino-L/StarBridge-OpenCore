import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/chat_bubble_palette.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_nightfall.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sides.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

import 'package:starbridge_interaction/starbridge_interaction.dart';

/// Whether the 夜幕之声 flow layer paints anything at [phase] inside [area]
/// (the whole bubble by default).
Future<bool> _paints(double phase, {Rect? area}) async {
  final recorder = ui.PictureRecorder();
  paintNightfallSignalFlow(
    Canvas(recorder),
    RRect.fromLTRBR(0, 0, 240, 64, const Radius.circular(3)),
    phase,
    ChatBubblePalette.nightfallDark,
  );
  final image = await recorder.endRecording().toImage(240, 64);
  final data = await image.toByteData();
  image.dispose();
  final bytes = data!.buffer.asUint8List();
  final box = area ?? const Rect.fromLTWH(0, 0, 240, 64);
  for (var y = box.top.toInt(); y < box.bottom; y++) {
    for (var x = box.left.toInt(); x < box.right; x++) {
      if (bytes[(y * 240 + x) * 4 + 3] != 0) return true;
    }
  }
  return false;
}

void main() {
  testWidgets('the shop 夜幕之声 skin uses the r6 look in both themes', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      late ChatBubbleSkin skin;
      await tester.pumpWidget(
        scopedApp(
          Builder(
            builder: (context) => Theme(
              data: Theme.of(context).copyWith(brightness: brightness),
              child: Builder(
                builder: (context) {
                  skin = resolveChatBubbleSkin(
                    'bubble.nightfall-signal',
                    context,
                  )!;
                  return const SizedBox();
                },
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      // Localizations load first; the skin resolves on the next frame.
      await tester.pump();
      final reason = '$brightness';
      expect(skin.shape, same(nightfallSignalShape), reason: reason);
      // The painter draws its own hairline frame: no border, no glow.
      expect(skin.ownBorder.a, 0, reason: reason);
      expect(skin.otherBorder.a, 0, reason: reason);
      expect(skin.outlineGlow, isNull, reason: reason);
      expect(skin.radius, 3, reason: reason);
      expect(skin.padding, const EdgeInsets.fromLTRB(16, 13, 16, 10));
      // R1 P1-3: the in-game menu layout gets the same room, both sides.
      expect(skin.legacyPadding, skin.padding, reason: reason);
      expect(skin.forOther().legacyPadding, skin.padding, reason: reason);
      // R1 P1-2: a bubble that starts flowing mid-cycle stays quiet first.
      expect(skin.motion!.quietOnJoin, isTrue, reason: reason);
      expect(skin.forOther().motion!.quietOnJoin, isTrue, reason: reason);
      // The glitch is the flow layer; no contour light runs round the edge.
      expect(skin.motion, isNotNull, reason: reason);
      expect(skin.motion!.flowPaint, isNotNull, reason: reason);
      expect(skin.motion!.flowShape, isNull, reason: reason);
    }
  });

  test('a bubble that starts flowing does not open with a glitch', () async {
    // A flow slot starts at phase 0 (after a scroll stops, on becoming
    // visible): the first part of the cycle is quiet.
    for (final phase in const [0.0, .05, .1, .15, .2]) {
      expect(await _paints(phase), isFalse, reason: 'phase $phase');
    }
  });

  test('the bursts still happen, twice a cycle', () async {
    var bursts = 0;
    var inBurst = false;
    for (var i = 0; i < 240; i++) {
      final now = await _paints(i / 240);
      if (now && !inBurst) bursts++;
      inBurst = now;
    }
    expect(bursts, 2);
  });

  test('a burst never paints over the text and time area', () async {
    // Every step of both bursts: something paints, but nothing lands inside
    // the bubble's content box (padding 16/13/16/10 of a 240×64 bubble).
    const content = Rect.fromLTRB(16, 13, 224, 54);
    var burstFrames = 0;
    for (var i = 0; i < 480; i++) {
      final phase = i / 480;
      if (!await _paints(phase)) continue;
      burstFrames++;
      expect(await _paints(phase, area: content), isFalse, reason: '$phase');
    }
    expect(burstFrames, greaterThan(0));
  });
}
