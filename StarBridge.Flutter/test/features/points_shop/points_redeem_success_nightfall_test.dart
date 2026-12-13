import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/points_redeem_success_palette.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_card.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_effect.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_nightfall.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

final _frame = find.byWidgetPredicate(
  (widget) =>
      widget is CustomPaint && widget.painter is PointsRedeemSuccessPainter,
);

PointsRedeemSuccessPainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_frame).painter! as PointsRedeemSuccessPainter;

Transform _motion(WidgetTester tester) => tester.widget<Transform>(
  find.byKey(const ValueKey('redeem-success-motion')),
);

Future<void> _mount(WidgetTester tester, {bool reduced = false}) async {
  await tester.pumpWidget(
    scopedApp(
      Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: PointsRedeemSuccessCard(
              effect: PointsRedeemSuccessEffect.nightfall,
              itemName: '夜幕之声',
              successLabel: '已兑换',
              balanceLabel: '剩余点数 1,450',
              primaryLabel: '立即装备',
              secondaryLabel: '稍后',
              onPrimary: (_) {},
              onSecondary: (_) {},
            ),
          ),
        ),
      ),
      InteractionSuite.standard,
    ),
  );
  await tester.pump();
}

/// Paints the frame at [ms] on a 1076 × 640 card (the shop's visor card).
Future<List<int>> _paint(double ms) async {
  const size = Size(1076, 640);
  final painter = PointsRedeemSuccessPainter(
    effect: PointsRedeemSuccessEffect.nightfall,
    progress: ms / PointsRedeemSuccessMotion.durationMs,
    scheme: const ColorScheme.dark(),
  );
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  final data = (await image.toByteData())!;
  image.dispose();
  picture.dispose();
  return data.buffer.asUint8List();
}

/// Bright pixels in a thin band just above and on the top edge, away from
/// the centre lamp: the oscilloscope line swinging up out of the tube.
int _scopeAboveTop(List<int> pixels) {
  const width = 1076;
  var count = 0;
  for (var y = 0; y < 7; y++) {
    for (var x = 300; x < 776; x++) {
      if ((x - 538).abs() < 30) continue;
      final i = (y * width + x) * 4;
      if (pixels[i] > 200 && pixels[i + 1] > 200 && pixels[i + 2] > 150) {
        count++;
      }
    }
  }
  return count;
}

void main() {
  testWidgets('Nightfall Signal plays once on its own frame and holds', (
    tester,
  ) async {
    await _mount(tester);
    expect(_painter(tester).frame, PointsRedeemSuccessFrame.nightfall);
    expect(_painter(tester).progress, 0);
    await tester.pump(const Duration(milliseconds: 1300));
    expect(_painter(tester).motion.impact, closeTo(1, 0.00001));
    expect(_motion(tester).transform.entry(0, 0), closeTo(1.025, 0.0001));
    expect(_motion(tester).transform.entry(1, 3), 0);
    await tester.pump(
      PointsRedeemSuccessCard.effectDuration -
          const Duration(milliseconds: 1300),
    );
    expect(_painter(tester).progress, 1);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(_painter(tester).progress, 1);
    expect(_motion(tester).transform.isIdentity(), isTrue);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion starts on the final Nightfall frame', (
    tester,
  ) async {
    await _mount(tester, reduced: true);
    expect(_painter(tester).frame, PointsRedeemSuccessFrame.nightfall);
    expect(_painter(tester).progress, 1);
    expect(find.byType(PointsRedeemSuccessArt), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('glitch follows the bubble r6 language', () {
    // quiet at the start and after 1.8 s; one burst before the close, one after
    for (var ms = 0.0; ms <= PointsRedeemSuccessMotion.durationMs; ms += 5) {
      final on = nightfallGlitchAt(ms);
      final inBurst = (ms >= 1000 && ms < 1300) || (ms >= 1500 && ms < 1800);
      expect(on, inBurst, reason: '$ms ms');
    }
    for (final start in [1000.0, 1500.0]) {
      final steps = [
        for (var step = 0; step < 3; step++)
          nightfallGlitchSlices(start + step * 100 + 10),
      ];
      for (final (step, slices) in steps.indexed) {
        expect(slices, hasLength(2));
        // held for the whole 100 ms step, no easing
        expect(nightfallGlitchSlices(start + step * 100 + 90), slices);
        final (_, h0, dx0) = slices[0];
        final (_, h1, dx1) = slices[1];
        expect(dx0, step.isEven ? 5.0 : -3.5);
        expect(dx1, -dx0);
        for (final h in [h0, h1]) {
          expect(h, inInclusiveRange(6, 13));
        }
      }
      expect(steps[0], isNot(steps[1]));
      expect(steps[1], isNot(steps[2]));
    }
  });

  test('every 20 ms of the timeline paints', () async {
    for (var ms = 0.0; ms <= PointsRedeemSuccessMotion.durationMs; ms += 20) {
      await _paint(ms);
    }
  });

  test(
    'the oscilloscope line swings on the hit and lies flat at rest',
    () async {
      expect(_scopeAboveTop(await _paint(1250)), 0);
      expect(_scopeAboveTop(await _paint(1360)), greaterThan(20));
      expect(_scopeAboveTop(await _paint(2800)), 0);
    },
  );

  test('the plate is the visor black and the rest tube is yellow', () async {
    final pixels = await _paint(2800);
    const width = 1076;
    final centre = (320 * width + 538) * 4;
    const black = PointsRedeemSuccessPalette.nightfallBlack;
    expect(pixels[centre], closeTo((black.r * 255).round(), 6));
    expect(pixels[centre + 2], closeTo((black.b * 255).round(), 6));
    // the right edge of the plate carries the settled yellow tube
    var yellow = false;
    for (var x = width - 20; x < width - 8 && !yellow; x++) {
      final i = (320 * width + x) * 4;
      yellow =
          pixels[i] > 110 &&
          pixels[i + 1] > 100 &&
          pixels[i + 2] < pixels[i] * 0.6;
    }
    expect(yellow, isTrue);
  });
}
