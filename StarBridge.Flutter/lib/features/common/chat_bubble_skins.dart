import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/styles/chat_bubble_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'chat_bubble_nightfall.dart';
import 'chat_bubble_nightshade.dart';
import 'chat_bubble_skin.dart';
import 'chat_bubble_skin_source.dart';
import 'chat_bubble_skins_074.dart';
import 'chat_bubble_sky.dart';
import 'chat_bubble_verdict.dart';

typedef _EdgePainter = void Function(Canvas, RRect, double, ChatBubbleColors);

typedef _SkinSpec = ({
  ChatBubbleColors dark,
  ChatBubbleColors light,
  _EdgePainter paint,
  ChatBubbleShape? shape,
  double radius,
  double cut,
  bool animates,
});

const _verdictCut = 10.0;
const _nightfallPadding = EdgeInsets.fromLTRB(16, 13, 16, 10);
const _mainPadding = EdgeInsets.fromLTRB(14, 10, 14, 9);

const Map<String, _SkinSpec> _skins = {
  'bubble.nightshade': (
    dark: ChatBubblePalette.nightshadeDark,
    light: ChatBubblePalette.nightshadeLight,
    paint: _nightshade,
    shape: _nightshadeShape,
    radius: 0,
    cut: 0,
    animates: true,
  ),
  'bubble.verdict': (
    dark: ChatBubblePalette.verdictDark,
    light: ChatBubblePalette.verdictLight,
    paint: _verdict,
    shape: null,
    radius: 2,
    cut: _verdictCut,
    animates: true,
  ),
  'bubble.nightfall-signal': (
    dark: ChatBubblePalette.nightfallDark,
    light: ChatBubblePalette.nightfallLight,
    paint: paintNightfallSignal,
    shape: nightfallSignalShape,
    radius: 3,
    cut: 0,
    animates: true,
  ),
  // D399/D401: moving skins 星云 and 极光, added alongside (not on sale yet).
  'bubble.nebula': (
    dark: ChatBubblePalette.nebulaDark,
    light: ChatBubblePalette.nebulaLight,
    paint: paintNebulaSkin,
    shape: null,
    radius: 16,
    cut: 0,
    animates: true,
  ),
  'bubble.aurora': (
    dark: ChatBubblePalette.auroraDark,
    light: ChatBubblePalette.auroraLight,
    paint: paintAuroraSkin,
    shape: null,
    radius: 12,
    cut: 0,
    animates: true,
  ),
  // D401 static candidates replacing 星图 / 座舱 (not on sale yet).
  'bubble.blueprint': (
    dark: ChatBubblePalette.blueprintDark,
    light: ChatBubblePalette.blueprintLight,
    paint: paintBlueprintSkin,
    shape: null,
    radius: 4,
    cut: 0,
    animates: false,
  ),
  'bubble.contour': (
    dark: ChatBubblePalette.contourDark,
    light: ChatBubblePalette.contourLight,
    paint: paintContourSkin,
    shape: null,
    radius: 10,
    cut: 0,
    animates: false,
  ),
  'bubble.contour-jade': (
    dark: ChatBubblePalette.contourJadeDark,
    light: ChatBubblePalette.contourJadeLight,
    paint: paintContourSkin,
    shape: null,
    radius: 10,
    cut: 0,
    animates: false,
  ),
  'bubble.contour-titanium': (
    dark: ChatBubblePalette.contourTitaniumDark,
    light: ChatBubblePalette.contourTitaniumLight,
    paint: paintContourSkin,
    shape: null,
    radius: 10,
    cut: 0,
    animates: false,
  ),
  'bubble.ceramic': (
    dark: ChatBubblePalette.ceramicDark,
    light: ChatBubblePalette.ceramicLight,
    paint: paintCeramicSkin,
    shape: null,
    radius: 6,
    cut: 0,
    animates: false,
  ),
  'bubble.carbon': (
    dark: ChatBubblePalette.carbonDark,
    light: ChatBubblePalette.carbonLight,
    paint: paintCarbonSkin,
    shape: null,
    radius: 5,
    cut: 0,
    animates: false,
  ),
};

final ChatBubbleSkinResolver resolveChatBubbleSkin = ChatBubbleSkins.lookup;

final _plates = <(String, bool), ChatBubbleAccent>{};

abstract final class ChatBubbleSkins {
  /// Unknown ids leave the caller's normal default/scope lookup in charge.
  static ChatBubbleSkin? lookup(String itemId, BuildContext context) {
    if (itemId == 'bubble.sky') {
      final dark = Theme.of(context).brightness == Brightness.dark;
      final timeColor = context.tokens.colors.textSecondary;
      ChatBubbleSkin at(DateTime sentAt, Duration offset, bool incoming) =>
          skyBubbleSkin(
            dark: dark,
            sentAt: sentAt,
            offset: offset,
            incoming: incoming,
            timeColor: timeColor,
          );
      final now = DateTime.now();
      return at(now, now.timeZoneOffset, false).withTiming(at);
    }
    final spec = _skins[itemId];
    if (spec == null) return null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = dark ? spec.dark : spec.light;
    final halo = switch (itemId) {
      'bubble.nightshade' => colors.accent,
      'bubble.verdict' =>
        dark ? ChatBubblePalette.verdictMetalHighlight : colors.edge,
      'bubble.nightfall-signal' => ChatBubblePalette.signalYellow,
      'bubble.nebula' || 'bubble.aurora' => colors.edge,
      _ => ChatBubblePalette.signalGlow,
    };
    // D473 (r6): 夜幕之声 draws its own hairline frame; no outer border or glow.
    final nightfall = itemId == 'bubble.nightfall-signal';
    final glow = spec.animates && !nightfall
        ? BoxShadow(
            color: halo.withValues(alpha: dark ? .30 : .32),
            blurRadius: 8,
            spreadRadius: 1.3,
          )
        : null;
    // D452: the contour terrain is drawn per message from its seed.
    final contour = spec.paint == paintContourSkin;
    late final ChatBubbleSkin skin;
    return skin = ChatBubbleSkin(
      seeded: contour
          ? (seed) => skin.withAccent(
              (canvas, outline, t) =>
                  paintContourSkin(canvas, outline, t, colors, seed: seed),
            )
          : null,
      ownFill: colors.own,
      otherFill: colors.other,
      ownBorder: nightfall ? colors.edge.withValues(alpha: 0) : colors.edge,
      otherBorder: nightfall ? colors.edge.withValues(alpha: 0) : colors.edge,
      timeColor: spec.animates
          ? context.tokens.colors.textPrimary
          : context.tokens.colors.textSecondary,
      shape: spec.shape,
      radius: spec.radius,
      tailRadius: spec.radius,
      continuedRadius: switch (itemId) {
        'bubble.nebula' => 12,
        'bubble.aurora' => 8,
        'bubble.blueprint' || 'bubble.ceramic' => 3,
        'bubble.contour' ||
        'bubble.contour-jade' ||
        'bubble.contour-titanium' => 8,
        'bubble.carbon' => 4,
        'bubble.nightfall-signal' => 3,
        _ => 6,
      },
      cornerCut: spec.cut,
      // 夜幕之声 keeps room for its bar, codes and HUD marks in the margins.
      padding: nightfall ? _nightfallPadding : _mainPadding,
      // R1 P1-3: the in-game menu layout keeps the same room for the codes;
      // 裁决 likewise keeps its spine, seam and cap clear of the text there.
      legacyPadding: nightfall
          ? _nightfallPadding
          : itemId == 'bubble.verdict'
          ? _mainPadding
          : null,
      gradientEnd: colors.gradientEnd,
      // Every skin has depth: lit from above, a soft shade at the bottom.
      plateGradient: (fill) => _material(itemId, dark, fill, colors),
      outlineGlow: glow,
      motion: spec.animates
          ? ChatBubbleMotionDescription(
              sweepColor: colors.accent,
              layers: itemId == 'bubble.verdict'
                  ? const VerdictLayers()
                  : itemId == 'bubble.nightshade'
                  ? const NightshadeLayers()
                  : null,
              entranceDuration: itemId == 'bubble.verdict'
                  ? VerdictLayers.duration
                  : itemId == 'bubble.nightshade'
                  ? NightshadeLayers.duration
                  : const Duration(milliseconds: 800),
              flowColor: switch (itemId) {
                'bubble.nightshade' => ChatBubblePalette.nightshadeFlow,
                'bubble.nebula' ||
                'bubble.aurora' ||
                'bubble.nightfall-signal' => colors.accent,
                'bubble.verdict' =>
                  dark
                      ? ChatBubblePalette.verdictMetalHighlight
                      : colors.inner!,
                _ => ChatBubblePalette.signalGlow,
              },
              // D399: the space skins drift slowly instead of a contour light.
              // R1 P1-2: no burst on the first frames of a joining bubble.
              quietOnJoin: nightfall,
              flowPaint: switch (itemId) {
                'bubble.nebula' => (canvas, outline, phase) => paintNebulaFlow(
                  canvas,
                  outline.deflate(1.5),
                  phase,
                  colors,
                ),
                'bubble.aurora' => (canvas, outline, phase) => paintAuroraFlow(
                  canvas,
                  outline.deflate(.8),
                  phase,
                  colors,
                ),
                // r6: two short glitch bursts per cycle, never at its start.
                'bubble.nightfall-signal' => (
                  canvas,
                  outline,
                  phase,
                ) => paintNightfallSignalFlow(canvas, outline, phase, colors),
                _ => null,
              },
            )
          : null,
      paintAccent: (canvas, outline, t) =>
          spec.paint(canvas, outline, t, colors),
      // R1 P2-3: one painter per skin and theme, so a rebuild does not
      // count as a plate change and repaint the weave.
      paintPlate: switch (itemId) {
        'bubble.carbon' => _plates.putIfAbsent(
          (itemId, dark),
          () =>
              (canvas, outline, t) =>
                  paintCarbonPlate(canvas, outline, colors, dark: dark),
        ),
        _ => null,
      },
    );
  }
}

Gradient _material(String id, bool dark, Color fill, ChatBubbleColors colors) {
  Color tint(Color color, double amount) =>
      Color.alphaBlend(color.withValues(alpha: amount), fill);
  final shade = tint(ChatBubblePalette.plateShade, dark ? .22 : .06);

  return switch (id) {
    'bubble.nightshade' => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        tint(colors.inner!, dark ? .44 : .26),
        tint(colors.inner!, dark ? .12 : .07),
        fill,
        Color.alphaBlend(colors.edge.withValues(alpha: .22), shade),
      ],
      stops: const [0, .22, .5, 1],
    ),
    'bubble.verdict' => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        tint(colors.inner!, .23),
        fill,
        tint(colors.edge, .18),
        tint(ChatBubblePalette.verdictMetalHighlight, .13),
        tint(colors.edge, .16),
        tint(ChatBubblePalette.verdictMetalHighlight, .20),
        tint(ChatBubblePalette.verdictMetalHighlight, .16),
        tint(colors.edge, .14),
        tint(colors.inner!, .16),
        fill,
        tint(colors.edge, .18),
      ],
      stops: const [0, .26, .38, .415, .424, .49, .503, .522, .55, .64, 1],
    ),
    'bubble.nebula' => RadialGradient(
      center: const Alignment(-.6, -1.3),
      radius: 1.7,
      colors: [
        tint(colors.inner!, dark ? .30 : .16),
        tint(colors.edge, dark ? .16 : .10),
        fill,
        shade,
      ],
      stops: const [0, .34, .74, 1],
    ),
    'bubble.blueprint' ||
    'bubble.contour' ||
    'bubble.contour-jade' ||
    'bubble.contour-titanium' ||
    'bubble.ceramic' ||
    'bubble.carbon' => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [tint(colors.edge, dark ? .12 : .08), fill, shade],
      stops: const [0, .5, 1],
    ),
    'bubble.aurora' => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        tint(colors.edge, dark ? .24 : .14),
        tint(colors.inner!, dark ? .08 : .05),
        fill,
        shade,
      ],
      stops: const [0, .26, .6, 1],
    ),
    _ => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        tint(colors.accent, dark ? .06 : .03),
        fill,
        dark
            ? Color.alphaBlend(
                ChatBubblePalette.signalMetal.withValues(alpha: .9),
                shade,
              )
            : tint(ChatBubblePalette.signalMetal, .09),
      ],
      stops: const [0, .34, 1],
    ),
  };
}

Paint _stroke(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeJoin = StrokeJoin.round;

Path _nightshadeShape(RRect outline) {
  final Rect(:left, :top, :right, :bottom, :shortestSide) = outline.outerRect;
  final cut = math.min(13.0, shortestSide / 3);
  final topLeftCut = math.min(cut + outline.tlRadiusX, shortestSide / 2);
  final topRight = math.min(outline.trRadiusX, shortestSide / 4);
  return Path()
    ..moveTo(left + topLeftCut, top)
    ..lineTo(right - topRight, top)
    ..quadraticBezierTo(right, top, right, top + topRight)
    ..lineTo(right, bottom - cut)
    ..lineTo(right - cut, bottom)
    ..lineTo(left, bottom)
    ..lineTo(left, top + topLeftCut)
    ..close();
}

double _pulse(double t) => t > 0 && t < 1 ? math.sin(math.pi * t) : 0;

void _nightshade(Canvas canvas, RRect outline, double t, ChatBubbleColors c) {
  final rim = outline.deflate(1);
  final path = _nightshadeShape(rim);
  final edgeLight = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [c.accent, c.inner!, c.edge, c.edge],
    stops: const [0, .24, .70, 1],
  ).createShader(rim.outerRect);
  canvas.drawPath(
    path,
    _stroke(c.accent, 3.4)
      ..shader = edgeLight
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.1),
  );
  canvas.drawPath(path, _stroke(c.accent, 1.45)..shader = edgeLight);
  canvas.drawPath(
    _nightshadeShape(outline.deflate(3.6)),
    _stroke(c.inner!.withValues(alpha: .62), .85),
  );
  // Static detail: a lit top edge after the chamfer and three etched chevrons.
  final r = rim.outerRect;
  final chamfer = math.min(13.0, r.shortestSide / 3) + 2;
  canvas.drawLine(
    Offset(r.left + chamfer, r.top + 1.2),
    Offset(r.left + chamfer + r.width * .34, r.top + 1.2),
    _stroke(c.accent.withValues(alpha: .85), 1.3),
  );
  for (var i = 0; i < 3; i++) {
    final x = r.left + 8 + i * 4.5;
    canvas.drawLine(
      Offset(x, r.bottom - 4),
      Offset(x + 3, r.bottom - 8.5),
      _stroke(c.accent.withValues(alpha: .72 - i * .16), 1.3),
    );
  }

  final strength = _pulse(t);
  if (strength == 0) return;
  final track = path.computeMetrics().first;
  final tip = track.length * t;
  final trail = track.extractPath(math.max(0, tip - track.length * .18), tip);
  final light = c.accent.withValues(alpha: strength);
  canvas.drawPath(
    trail,
    _stroke(light, 5)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
  );
  canvas.drawPath(trail, _stroke(light, 2.5));
}

void _verdict(Canvas canvas, RRect outline, double t, ChatBubbleColors c) {
  final rim = outline.deflate(.8);
  final metal = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [ChatBubblePalette.verdictMetalHighlight, c.edge, c.edge],
    stops: const [0, .5, 1],
  ).createShader(rim.outerRect);
  canvas.drawPath(
    chatBubbleOutline(rim, _verdictCut),
    _stroke(c.edge, 1.4)..shader = metal,
  );
  canvas.drawPath(
    chatBubbleOutline(outline.deflate(3), _verdictCut - 2),
    _stroke(c.inner!, 1),
  );

  final r = rim.outerRect;
  // Static detail: a polished top highlight and a second, finer cut line.
  canvas.drawLine(
    Offset(r.left + 5, r.top + 1.6),
    Offset(r.left + r.width * .6, r.top + 1.6),
    _stroke(
      ChatBubblePalette.verdictMetalHighlight.withValues(alpha: .85),
      1.1,
    ),
  );
  final cut = math.min(_verdictCut, r.shortestSide / 2);
  canvas.drawLine(
    Offset(r.right - 4.5, r.bottom - cut - 4.5),
    Offset(r.right - cut - 4.5, r.bottom - 4.5),
    _stroke(c.accent.withValues(alpha: .78), 1.1),
  );
  final from = Offset(r.right, r.bottom - cut);
  final to = Offset(r.right - cut, r.bottom);
  final strength = _pulse(t);
  if (strength > 0) {
    canvas.drawLine(
      from,
      to,
      _stroke(c.accent.withValues(alpha: strength), 5)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.4),
    );
  }
  canvas.drawLine(from, to, _stroke(c.accent, 1.6 + strength * 1.1));
}
