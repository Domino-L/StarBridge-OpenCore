import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../design_system/styles/chat_bubble_palette.dart';
import 'chat_bubble_contour_field.dart';

// 0.7.4 skins added by D399/D401 (moving 星云 and 极光; static 蓝图, 等高线,
// 白甲, 碳纤维). Kept apart from the registry for the file size budget.

Paint _stroke(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeJoin = StrokeJoin.round;

double _pulse(double t) => t > 0 && t < 1 ? math.sin(math.pi * t) : 0;

// D399 "星云": an iridescent rim over large, soft camouflage-like nebula
// patches (only the feel; no game's pattern or art). A second layer moves
// across the bubble with the shared flow clock.
void paintNebulaSkin(
  Canvas canvas,
  RRect outline,
  double t,
  ChatBubbleColors c,
) {
  final rim = outline.deflate(1).scaleRadii();
  final shimmer = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [c.inner!, c.edge, c.accent, c.edge],
    stops: const [0, .35, .7, 1],
  ).createShader(rim.outerRect);
  canvas.drawRRect(
    rim,
    _stroke(c.edge, 3)
      ..shader = shimmer
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
  );
  canvas.drawRRect(rim, _stroke(c.edge, 1.4)..shader = shimmer);
  _paintNebulaPatches(canvas, rim, c, .14);
  final strength = _pulse(t);
  if (strength > 0) {
    canvas.drawRRect(
      rim,
      _stroke(c.accent.withValues(alpha: strength * .7), 2.4)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
  }
}

// D401 "极光": luminous curtains hanging inside the bubble under a glowing
// rim; the flow clock sways and brightens them.
void paintAuroraSkin(
  Canvas canvas,
  RRect outline,
  double t,
  ChatBubbleColors c,
) {
  final rim = outline.deflate(1).scaleRadii();
  final edge = LinearGradient(
    colors: [c.edge, c.accent, c.inner!, c.edge],
    stops: const [0, .35, .7, 1],
  ).createShader(rim.outerRect);
  canvas.drawRRect(
    rim,
    _stroke(c.edge, 3)
      ..shader = edge
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.4),
  );
  canvas.drawRRect(rim, _stroke(c.edge, 1.3)..shader = edge);
  paintAuroraCurtains(canvas, rim, 0, c, .46);
}

/// Repeat the same patch pattern horizontally and move it one tile per cycle.
void paintNebulaFlow(
  Canvas canvas,
  RRect rim,
  double phase,
  ChatBubbleColors c,
) => _paintNebulaPatches(canvas, rim, c, .22, phase: phase);

void _paintNebulaPatches(
  Canvas canvas,
  RRect rim,
  ChatBubbleColors c,
  double alpha, {
  double? phase,
}) {
  final r = rim.outerRect;
  if (r.isEmpty) return;
  final tileWidth = r.width.clamp(144.0, 240.0).toDouble();
  final travel = phase == null ? 0.0 : (phase % 1) * tileWidth;
  final patternWidth = phase == null ? r.width : tileWidth;
  final patternHeight = phase == null ? r.height : math.min(r.height, 100.0);
  final colors = [c.inner!, c.edge, c.accent];
  canvas.save();
  canvas.clipRRect(rim);
  for (var i = 0; i < 6; i++) {
    final angle = 2 * math.pi * (i / 6);
    final center = Offset(
      r.left + patternWidth * ((i * .37 + .12) % 1) + math.sin(angle) * 22,
      r.top + r.height * ((i * .53 + .2) % 1) + math.cos(angle) * 5,
    );
    final size = patternHeight * (.45 + (i % 3) * .14);
    final blob = Path();
    for (var k = 0; k <= 24; k++) {
      final a = 2 * math.pi * k / 24;
      final lobe =
          1 + .22 * math.sin(3 * a + i) + .12 * math.sin(5 * a + 2 * i);
      final point =
          center +
          Offset(math.cos(a) * size * 1.6 * lobe, math.sin(a) * size * lobe);
      k == 0
          ? blob.moveTo(point.dx, point.dy)
          : blob.lineTo(point.dx, point.dy);
    }
    blob.close();
    final blur = size * .35;
    final paint = Paint()
      ..color = colors[i % 3].withValues(alpha: alpha)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    if (phase == null) {
      canvas.drawPath(blob, paint);
      continue;
    }
    // Include neighboring copies wherever the blurred patch reaches the clip.
    // Copies share the same paint order across the wrap.
    final bounds = blob.getBounds().inflate(4 * blur);
    final firstTile = ((r.left - bounds.right - travel) / tileWidth).ceil();
    final lastTile = ((r.right - bounds.left - travel) / tileWidth).floor();
    for (var tile = firstTile; tile <= lastTile; tile++) {
      canvas.drawPath(blob.shift(Offset(travel + tile * tileWidth, 0)), paint);
    }
  }
  canvas.restore();
}

/// Aurora curtains: soft vertical ribbons fading downward, clipped to the
/// bubble. [phase] sways them; 0 is the still frame.
void paintAuroraCurtains(
  Canvas canvas,
  RRect rim,
  double phase,
  ChatBubbleColors c,
  double alpha,
) {
  final r = rim.outerRect;
  final colors = [c.accent, c.edge, c.inner!];
  canvas.save();
  canvas.clipRRect(rim);
  for (var i = 0; i < 4; i++) {
    final sway = math.sin(2 * math.pi * (phase + i / 4)) * 14;
    final x = r.left + r.width * (.14 + i * .25) + sway;
    double wave(double y) =>
        math.sin((y - r.top) / 9 + i + phase * 2 * math.pi) * 4;
    final ribbon = Path()..moveTo(x - 5 + wave(r.top), r.top);
    for (var y = r.top; y <= r.bottom; y += 4) {
      ribbon.lineTo(x - 5 + wave(y), y);
    }
    for (var y = r.bottom; y >= r.top; y -= 4) {
      ribbon.lineTo(x + 10 + wave(y), y);
    }
    ribbon.close();
    canvas.drawPath(
      ribbon,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colors[i % 3].withValues(alpha: alpha),
            colors[i % 3].withValues(alpha: alpha * .35),
            colors[i % 3].withValues(alpha: 0),
          ],
          stops: const [0, .45, .9],
        ).createShader(r)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
    );
  }
  canvas.restore();
}

/// D401 "极光" movement: the curtains sway and glow brighter.
void paintAuroraFlow(
  Canvas canvas,
  RRect rim,
  double phase,
  ChatBubbleColors c,
) => paintAuroraCurtains(canvas, rim, phase, c, .32);

// D401 static candidate (charting) "蓝图": a fine grid with dimension marks.
void paintBlueprintSkin(
  Canvas canvas,
  RRect outline,
  double t,
  ChatBubbleColors c,
) {
  final rim = outline.deflate(.8).scaleRadii();
  final r = rim.outerRect;
  canvas.save();
  canvas.clipRRect(rim);
  final grid = _stroke(c.edge.withValues(alpha: .10), .6);
  for (var x = r.left + 8; x < r.right; x += 8) {
    canvas.drawLine(Offset(x, r.top), Offset(x, r.bottom), grid);
  }
  for (var y = r.top + 8; y < r.bottom; y += 8) {
    canvas.drawLine(Offset(r.left, y), Offset(r.right, y), grid);
  }
  canvas.restore();
  canvas.drawRRect(rim, _stroke(c.edge, 1.1));
  final mark = _stroke(c.accent, 1.2);
  for (final (x, y, dx, dy) in [
    (r.left, r.top, 1.0, 1.0),
    (r.right, r.bottom, -1.0, -1.0),
  ]) {
    canvas
      ..drawLine(
        Offset(x + dx * 3, y + dy * 3),
        Offset(x + dx * 14, y + dy * 3),
        mark,
      )
      ..drawLine(
        Offset(x + dx * 3, y + dy * 3),
        Offset(x + dx * 3, y + dy * 14),
        mark,
      )
      ..drawLine(
        Offset(x + dx * 14, y + dy * 1),
        Offset(x + dx * 14, y + dy * 5),
        mark,
      )
      ..drawLine(
        Offset(x + dx * 1, y + dy * 14),
        Offset(x + dx * 5, y + dy * 14),
        mark,
      );
  }
  final cross = Offset(r.right - 9, r.top + 8);
  final hair = _stroke(c.accent.withValues(alpha: .8), .7);
  canvas
    ..drawCircle(cross, 2.6, hair)
    ..drawLine(cross - const Offset(5, 0), cross + const Offset(5, 0), hair)
    ..drawLine(cross - const Offset(0, 5), cross + const Offset(0, 5), hair);
}

// D408 "等高线" with fine lines and a metallic rim. D452: the lines are one
// terrain that fills the whole bubble, short, long or multi-line, and never
// cross (see chat_bubble_contour_field.dart). Higher lines are brighter.
void paintContourSkin(
  Canvas canvas,
  RRect outline,
  double t,
  ChatBubbleColors c, {
  int seed = 0,
}) {
  final rim = outline.deflate(.8).scaleRadii();
  final map = contourMap(rim.outerRect, seed: seed);
  canvas.save();
  canvas.clipRRect(rim);
  for (final level in map.levels) {
    if (level.segments.isEmpty) continue;
    final path = Path();
    for (final (from, to) in level.segments) {
      path
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy);
    }
    canvas.drawPath(
      path,
      _stroke(
        c.edge.withValues(alpha: math.min(.62, .05 + .5 * level.height)),
        .9,
      ),
    );
  }
  for (final peak in map.peaks) {
    canvas.drawCircle(peak, 1.5, Paint()..color = c.accent);
  }
  canvas.restore();
  canvas.drawRRect(rim, _stroke(c.edge, 1.2));
}

// D401 static candidate (material) "白甲": ceramic plating, a stencil bar.
void paintCeramicSkin(
  Canvas canvas,
  RRect outline,
  double t,
  ChatBubbleColors c,
) {
  final rim = outline.deflate(.8).scaleRadii();
  final r = rim.outerRect;
  canvas.drawRRect(rim, _stroke(c.edge, 1.3));
  canvas.drawRRect(
    rim.deflate(3.2),
    _stroke(c.inner!.withValues(alpha: .16), .7),
  );
  canvas.drawRect(
    Rect.fromLTWH(r.left + 8, r.top + 3.4, 18, 3.2),
    Paint()..color = c.accent,
  );
  canvas.drawRect(
    Rect.fromLTWH(r.left + 29, r.top + 3.4, 5, 3.2),
    Paint()..color = c.accent.withValues(alpha: .6),
  );
  final screw = Paint()..color = c.inner!;
  for (final at in [
    Offset(r.right - 6, r.top + 6),
    Offset(r.right - 6, r.bottom - 6),
  ]) {
    canvas
      ..drawCircle(at, 1.6, screw)
      ..drawLine(
        at - const Offset(1.1, 0),
        at + const Offset(1.1, 0),
        _stroke(c.edge, .5),
      );
  }
}

// D419 "碳纤维": pure black, no red. A fine 2x2 twill is painted under the
// text (paintCarbonPlate): every tow is shaded round across its width, the
// horizontal and the vertical tows catch a diagonal highlight differently, so
// neighbouring cells alternate light and dark, and a clear-coat gloss sits on
// top. The accent only adds the rim. D424 = A: the larger weave.
void paintCarbonSkin(
  Canvas canvas,
  RRect outline,
  double t,
  ChatBubbleColors c,
) {
  final rim = outline.deflate(.6).scaleRadii();
  canvas
    ..drawRRect(rim, _stroke(c.edge.withValues(alpha: .75), 1))
    ..drawRRect(
      rim.deflate(1),
      _stroke(ChatBubblePalette.carbonTow.withValues(alpha: .07), .8),
    );
}

void paintCarbonPlate(
  Canvas canvas,
  RRect outline,
  ChatBubbleColors c, {
  required bool dark,
}) {
  final r = outline.outerRect;
  if (r.isEmpty) return;
  const cell = 3.2;
  const light = ChatBubblePalette.carbonTow;
  final shadow = c.inner!;
  final body = Paint(), core = Paint(), crest = Paint();
  for (var row = 0; row * cell < r.height; row++) {
    for (var col = 0; col * cell < r.width; col++) {
      final x = r.left + col * cell, y = r.top + row * cell;
      final along =
          (x + cell / 2 - r.left) / r.width -
          (y + cell / 2 - r.top) / r.height * .55;
      final band = math.exp(-math.pow((along - .38) / .2, 2).toDouble());
      final horizontal = (col - row) % 4 < 2;
      final level = horizontal
          ? .16 + .5 * band
          : .13 + .18 * (1 - band) + .06 * band;
      Rect across(double from, double to) => horizontal
          ? Rect.fromLTRB(x, y + cell * from, x + cell, y + cell * to)
          : Rect.fromLTRB(x + cell * from, y, x + cell * to, y + cell);
      if (dark) {
        body.color = light.withValues(alpha: level * .34);
        core.color = light.withValues(alpha: level * .25);
        crest.color = light.withValues(alpha: level * .1);
      } else {
        body.color = shadow.withValues(alpha: (1 - level) * .2);
        core.color = light.withValues(alpha: level * .45);
        crest.color = light.withValues(alpha: level * .2);
      }
      canvas
        ..drawRect(across(.08, .92), body)
        ..drawRect(across(.25, .75), core)
        ..drawRect(across(.4, .6), crest);
    }
  }
  // Clear coat: a soft gloss from the top, a thin specular streak, and a
  // little depth toward the bottom edge.
  canvas
    ..drawRect(
      Rect.fromLTRB(r.left, r.top, r.right, r.top + r.height * .45),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            light.withValues(alpha: dark ? .1 : .3),
            light.withValues(alpha: 0),
          ],
        ).createShader(r),
    )
    ..drawRect(
      Rect.fromLTWH(r.left, r.top + r.height * .16 - 1.1, r.width, 2.2),
      Paint()
        ..shader = LinearGradient(
          colors: [
            light.withValues(alpha: 0),
            light.withValues(alpha: dark ? .1 : .25),
            light.withValues(alpha: 0),
          ],
          stops: const [.18, .5, .82],
        ).createShader(r),
    );
  if (dark) {
    canvas.drawRect(
      r,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [shadow.withValues(alpha: 0), shadow.withValues(alpha: .25)],
          stops: const [.45, 1],
        ).createShader(r),
    );
  }
}
