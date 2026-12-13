import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/styles/points_redeem_success_palette.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_card.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_effect.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

const bubble = PointsCatalogItem(
  id: 'bubble.nightshade',
  kind: PointsItemKind.chatBubble,
);

const _nightshadeKeyVisual =
    'assets/overlay-appearances/NightShadow-key-visual.png';
const _publicHero = AssetImage(PrivateMediaBundle.standIn);

PointsRedeemSuccessCard successCard(
  PointsCatalogItem item, {
  VoidCallback? primary,
  VoidCallback? secondary,
  ImageProvider? heroImage,
}) => PointsRedeemSuccessCard(
  effect: switch (item) {
    PointsCatalogItem(id: 'visor.nightshade-v2', kind: PointsItemKind.visor) =>
      PointsRedeemSuccessEffect.nightshade,
    PointsCatalogItem(id: 'visor.verdict-v2', kind: PointsItemKind.visor) =>
      PointsRedeemSuccessEffect.verdict,
    _ => null,
  },
  itemName: switch (item.kind) {
    PointsItemKind.slot => '常用舰船展柜格子',
    PointsItemKind.chatBubble => '夜影聊天气泡',
    _ => item.id == nightshade.id ? '夜影' : '裁决',
  },
  successLabel: '已兑换',
  heroImage: heroImage,
  balanceLabel: '剩余点数 1,450',
  primaryLabel: '立即装备',
  secondaryLabel: '稍后',
  onPrimary: (_) => primary?.call(),
  onSecondary: (_) => secondary?.call(),
);

final frameLayer = find.byWidgetPredicate(
  (widget) =>
      widget is CustomPaint && widget.painter is PointsRedeemSuccessPainter,
);

Transform _motionTransform(WidgetTester tester) => tester.widget<Transform>(
  find.byKey(const ValueKey('redeem-success-motion')),
);

PointsRedeemSuccessPainter successPainter(WidgetTester tester) =>
    tester.widget<CustomPaint>(frameLayer).painter!
        as PointsRedeemSuccessPainter;

const _paintSize = Size(120, 110);

Future<List<int>> _pixels(
  void Function(Canvas) paint, {
  Size size = _paintSize,
}) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(
      size.width.toInt(),
      size.height.toInt(),
    );
    try {
      final data = (await image.toByteData())!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<bool> _hasArmourFlash(PointsRedeemSuccessPainter painter) async {
  const size = Size(420, 330);
  final pixels = await _pixels(
    (canvas) => painter.paint(canvas, size),
    size: size,
  );
  const white = PointsRedeemSuccessPalette.impactWhite;
  for (var i = 0; i < pixels.length; i += 4) {
    if (pixels[i] == (white.r * 255).round() &&
        pixels[i + 1] == (white.g * 255).round() &&
        pixels[i + 2] == (white.b * 255).round() &&
        pixels[i + 3] == 255) {
      return true;
    }
  }
  return false;
}

Future<void> _mount(
  WidgetTester tester,
  PointsCatalogItem item, {
  VoidCallback? primary,
  VoidCallback? secondary,
  bool systemReduced = false,
  bool interactionReduced = false,
  ImageProvider? heroImage,
}) async {
  await tester.pumpWidget(
    scopedApp(
      Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: systemReduced),
            child: successCard(
              item,
              primary: primary,
              secondary: secondary,
              heroImage: heroImage,
            ),
          ),
        ),
      ),
      InteractionSuite.standard,
      reduce: interactionReduced,
    ),
  );
  // Allow the app's localized home to mount without advancing effect time.
  await tester.pump();
}

final _art = find.byType(PointsRedeemSuccessArt);
final _title = find.byKey(const ValueKey('redeem-success-title'));

Future<void> _cacheArt(WidgetTester tester, ImageProvider image) async {
  await _mount(tester, showcase);
  final context = tester.element(frameLayer);
  await tester.runAsync(() => precacheImage(image, context));
}

final _modules = find.byKey(const ValueKey('redeem-success-promo'));

void _expectVisibleModules(WidgetTester tester) {
  expect(_modules, findsOneWidget);
  expect(tester.getSize(_modules).aspectRatio, closeTo(2400 / 920, 0.02));
  expect(
    find.descendant(of: _art, matching: find.byType(ShaderMask)),
    findsNothing,
  );
  expect(
    find.descendant(of: _art, matching: find.byType(ColorFiltered)),
    findsNothing,
  );
  expect(
    find.descendant(of: _art, matching: find.byType(ClipRect)),
    findsNothing,
  );
}

void main() {
  testWithPromoArt('both visor heroes are visible in the completed frame', (
    tester,
  ) async {
    await _cacheArt(tester, _publicHero);
    for (final item in [nightshade, verdict]) {
      await _mount(tester, item, heroImage: _publicHero);
      await tester.pump(PointsRedeemSuccessCard.effectDuration);
      _expectVisibleModules(tester);
      expect(find.text('已兑换'), findsOneWidget);
      expect(find.text('浮层外观 · 已获得'), findsNothing);
      expect(find.text('已加入你的外观中心'), findsNothing);
    }
  });

  testWidgets(
    'missing NightShadow hero leaves only the completed themed card',
    (tester) async {
      await _mount(
        tester,
        nightshade,
        systemReduced: true,
        heroImage: ExactAssetImage(
          _nightshadeKeyVisual,
          bundle: PrivateMediaBundle(present: false),
        ),
      );
      expect(_modules, findsNothing);
      expect(tester.getSize(_art).height, 0);
      expect(find.byType(Image), findsNothing);
      expect(successPainter(tester).frame, PointsRedeemSuccessFrame.nightshade);
      expect(successPainter(tester).progress, 1);
      expect(_motionTransform(tester).transform.isIdentity(), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWithPromoArt('installed NightShadow hero fills the themed card', (
    tester,
  ) async {
    final hero = ExactAssetImage(
      _nightshadeKeyVisual,
      bundle: PrivateMediaBundle(present: true),
    );
    await _cacheArt(tester, hero);
    await _mount(tester, nightshade, systemReduced: true, heroImage: hero);
    _expectVisibleModules(tester);
    expect(successPainter(tester).frame, PointsRedeemSuccessFrame.nightshade);
    expect(tester.takeException(), isNull);
  });

  testWithPromoArt('reduced motion displays both visor heroes immediately', (
    tester,
  ) async {
    await _cacheArt(tester, _publicHero);
    for (final item in [nightshade, verdict]) {
      await _mount(tester, item, systemReduced: true, heroImage: _publicHero);
      _expectVisibleModules(tester);
      expect(successPainter(tester).progress, 1);
      expect(_motionTransform(tester).transform.isIdentity(), isTrue);
    }
  });

  test('NightShadow trace stays visible until the graphite rim locks', () {
    for (var ms = 1300; ms <= 1820; ms++) {
      final motion = PointsRedeemSuccessMotion(
        PointsRedeemSuccessEffect.nightshade,
        ms / PointsRedeemSuccessMotion.durationMs,
      );
      if (ms <= 1700) expect(motion.nightTrace, greaterThanOrEqualTo(0.55));
      if (ms >= 1700) expect(motion.nightRimLock, closeTo(1, 0.00001));
    }
  });

  testWidgets('both visor effects play once and hold the final frame', (
    tester,
  ) async {
    for (final (item, effect) in [
      (nightshade, PointsRedeemSuccessEffect.nightshade),
      (verdict, PointsRedeemSuccessEffect.verdict),
    ]) {
      await _mount(tester, item);
      expect(successPainter(tester).effect, effect);
      expect(successPainter(tester).progress, 0);
      await tester.pump(const Duration(milliseconds: 1300));
      expect(successPainter(tester).motion.impact, closeTo(1, 0.00001));
      await tester.pump(
        PointsRedeemSuccessCard.effectDuration -
            const Duration(milliseconds: 1300),
      );
      expect(successPainter(tester).progress, 1);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(successPainter(tester).progress, 1);
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
  });

  testWidgets('visor impacts transform only the card at frame 39', (
    tester,
  ) async {
    for (final (item, drop) in [(nightshade, 0.0), (verdict, 4.0)]) {
      await _mount(tester, item);
      await tester.pump(const Duration(milliseconds: 1300));
      final painter = successPainter(tester);
      expect(painter.motion.impact, closeTo(1, 0.00001));
      final transform = _motionTransform(tester).transform;
      expect(transform.entry(0, 0), closeTo(1.025, 0.0001));
      expect(transform.entry(1, 3), drop);
      if (item == verdict) {
        expect(await tester.runAsync(() => _hasArmourFlash(painter)), isTrue);
      }
      expect(
        find.ancestor(
          of: find.byType(ModalBarrier),
          matching: find.byWidget(_motionTransform(tester)),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 450));
      expect(_motionTransform(tester).transform.isIdentity(), isTrue);
      expect(tester.widget<Opacity>(_title).opacity, 0);
    }
  });

  testWidgets(
    'reduced motion paints the final frame without transform or flash',
    (tester) async {
      for (final item in [nightshade, verdict]) {
        await _mount(tester, item);
        await tester.pump(PointsRedeemSuccessCard.effectDuration);
        final completed = successPainter(tester);
        await _mount(tester, item, systemReduced: true);
        final reduced = successPainter(tester);
        expect(reduced.progress, 1);
        final transform = _motionTransform(tester).transform;
        expect(transform.entry(0, 0), 1);
        expect(transform.entry(1, 3), 0);
        expect(reduced.motion.impact, 0);
        if (item == verdict) {
          expect(
            await tester.runAsync(() => _hasArmourFlash(reduced)),
            isFalse,
          );
        }
        await tester.runAsync(() async {
          final expected = await _pixels(
            (canvas) => completed.paint(canvas, _paintSize),
          );
          final actual = await _pixels(
            (canvas) => reduced.paint(canvas, _paintSize),
          );
          expect(actual, orderedEquals(expected));
        });
      }
    },
  );

  testWidgets('first click skips and second click activates the button', (
    tester,
  ) async {
    var equipped = 0;
    await _mount(tester, nightshade, primary: () => equipped++);
    final primary = find.text('立即装备');
    await tester.tapAt(tester.getCenter(primary));
    await tester.pump();
    expect(equipped, 0);
    expect(successPainter(tester).progress, 1);
    expect(find.byType(PointsRedeemSuccessCard), findsOneWidget);
    await tester.tap(primary);
    await tester.pump();
    expect(equipped, 1);
  });

  testWidgets('Escape skips without closing or triggering a button', (
    tester,
  ) async {
    var deferred = 0;
    await _mount(tester, verdict, secondary: () => deferred++);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(successPainter(tester).progress, 1);
    expect(find.byType(PointsRedeemSuccessCard), findsOneWidget);
    expect(deferred, 0);
    await tester.tap(find.text('稍后'));
    await tester.pump();
    expect(deferred, 1);
  });

  testWidgets('system reduced motion starts at the last frame', (tester) async {
    await _mount(tester, nightshade, systemReduced: true);
    expect(successPainter(tester).progress, 1);
  });

  testWidgets('interaction reduced motion starts at the last frame', (
    tester,
  ) async {
    await _mount(tester, verdict, interactionReduced: true);
    expect(successPainter(tester).progress, 1);
  });

  testWidgets('showcase slots and bubbles have no effect layer', (
    tester,
  ) async {
    for (final item in [showcase, bubble]) {
      await _mount(tester, item);
      final painter = successPainter(tester);
      expect(painter.effect, isNull);
      expect(painter.frame, PointsRedeemSuccessFrame.standard);
      expect(painter.progress, 1);
      expect(find.byType(StarBridgeIcon), findsNothing);
      expect(_art, findsNothing);
      expect(find.text('已兑换'), findsOneWidget);
    }
  });

  testWidgets('success cards carry no icons at all', (tester) async {
    final icons = find.descendant(
      of: find.byType(PointsRedeemSuccessCard),
      matching: find.byType(StarBridgeIcon),
    );
    for (final item in [nightshade, verdict, showcase, bubble]) {
      await _mount(tester, item, systemReduced: true);
      expect(icons, findsNothing);
    }
  });

  testWidgets(
    'visors start with only their black plate; slot has a normal frame',
    (tester) async {
      await _mount(tester, showcase);
      final standard = successPainter(tester);
      expect(standard.frame, PointsRedeemSuccessFrame.standard);
      expect(
        (Canvas canvas) => standard.paint(canvas, _paintSize),
        paints
          ..path(color: standard.scheme.surface, style: PaintingStyle.fill)
          ..path(
            color: standard.scheme.outlineVariant,
            style: PaintingStyle.stroke,
          ),
      );
      for (final (item, frame, top, bottom, color) in [
        (
          nightshade,
          PointsRedeemSuccessFrame.nightshade,
          20,
          10,
          PointsRedeemSuccessPalette.nightBlack,
        ),
        (
          verdict,
          PointsRedeemSuccessFrame.verdict,
          13,
          13,
          PointsRedeemSuccessPalette.verdictPlate,
        ),
      ]) {
        await _mount(tester, item);
        final initial = successPainter(tester);
        expect(initial.progress, 0);
        expect(initial.frame, frame);
        expect(tester.widget<Opacity>(_title).opacity, 0);
        await tester.runAsync(() async {
          final actual = await _pixels(
            (canvas) => initial.paint(canvas, _paintSize),
          );
          final plate = (Offset.zero & _paintSize).deflate(
            PointsRedeemSuccessPainter.margin - 2,
          );
          final unit = math.min(plate.width / 420, plate.height / 330);
          final upper = top * unit;
          final lower = bottom * unit;
          final expected = await _pixels((canvas) {
            final outline = Path()
              ..addPolygon([
                Offset(plate.left + upper, plate.top),
                Offset(plate.right - upper, plate.top),
                Offset(plate.right, plate.top + upper),
                Offset(plate.right, plate.bottom - lower),
                Offset(plate.right - lower, plate.bottom),
                Offset(plate.left + lower, plate.bottom),
                Offset(plate.left, plate.bottom - lower),
                Offset(plate.left, plate.top + upper),
              ], true);
            canvas.drawPath(outline, Paint()..color = color);
          });
          expect(actual, orderedEquals(expected));
        });
      }
    },
  );

  testWidgets('completed visor effects select their respective themed frames', (
    tester,
  ) async {
    for (final (item, frame) in [
      (nightshade, PointsRedeemSuccessFrame.nightshade),
      (verdict, PointsRedeemSuccessFrame.verdict),
    ]) {
      await _mount(tester, item);
      await tester.pump(PointsRedeemSuccessCard.effectDuration);
      final completed = successPainter(tester);
      expect(completed.progress, 1);
      expect(completed.frame, frame);
    }
  });
}
