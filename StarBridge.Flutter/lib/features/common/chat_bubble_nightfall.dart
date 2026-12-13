import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../design_system/styles/chat_bubble_palette.dart';

// 夜幕之声 bubble (bubble.nightfall-signal), final look r6 (user D473).
// Borrowed 2077 UI design language only, no logo, fonts or copied screens:
// a near-black plate, small solid yellow blocks (a thick left bar, a corner
// tab), a hairline frame, 45° chamfers and a stepped notch, micro codes with
// ヨルノコエ, a cyan channel ghost, a faint cyan HUD layer in the margins, and
// two short glitch bursts per flow cycle (never at a cycle's start, so a
// bubble that just begins to flow - after a scroll stop or on appearing -
// does not open with a glitch; hover never restarts the flow).

const _glyphs = 'アイウエオカキクケコ01#%&<>/=';

Paint _line(Color color, double width) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..color = color;

void _label(
  Canvas canvas,
  String text,
  Offset at,
  Color color,
  double size, {
  List<(String, Color)> more = const [],
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      children: [
        for (final (extra, tint) in more)
          TextSpan(
            text: extra,
            style: TextStyle(color: tint),
          ),
      ],
      style: TextStyle(
        color: color,
        // The app's display face (also the mono family of the theme).
        fontFamily: 'Saira',
        fontFamilyFallback: const ['Source Han Sans CN'],
        fontSize: size,
        fontWeight: FontWeight.w700,
        letterSpacing: .6,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  // Another person's bubble is drawn mirrored (D392): keep words readable.
  if (canvas.getTransform()[0] < 0) {
    final middle = at.dx + painter.width / 2;
    canvas
      ..save()
      ..translate(middle, 0)
      ..scale(-1, 1)
      ..translate(-middle, 0);
    painter.paint(canvas, at);
    canvas.restore();
    return;
  }
  painter.paint(canvas, at);
}

/// [t] runs 0→1 during the entrance: the code decodes from glyphs.
String _decoding(String code, double t) {
  if (t <= 0 || t >= 1) return code;
  final shown = (code.length * t).floor();
  final random = math.Random((t * 40).floor());
  return code.substring(0, shown) +
      String.fromCharCodes([
        for (var i = shown; i < code.length; i++)
          _glyphs.codeUnitAt(random.nextInt(_glyphs.length)),
      ]);
}

/// A cheap deterministic 0–1 noise for glitch timing.
double _hash(double v) {
  final x = math.sin(v * 127.1) * 43758.5453;
  return x - x.floorToDouble();
}

// ---- Plate --------------------------------------------------------------
// Borrowed design language only (see R4-2077-DESIGN-NOTES.md): a near-black
// plate, small solid yellow blocks (a thick left bar, a corner tab), hairline
// frame against thick bars, 45° chamfers and a stepped notch, dense micro
// codes in the corners, a cyan channel ghost, and short glitch bursts.

/// 45° top-right chamfer, a small bottom-left chamfer, and a stepped notch
/// in the bottom edge right of centre.
Path nightfallSignalShape(RRect outline) {
  final r = outline.outerRect;
  final cut = math.min(16.0, r.shortestSide / 2.8);
  final low = math.min(7.0, r.shortestSide / 6);
  final notchX = r.left + r.width * .62;
  final notchW = math.min(22.0, r.width * .18);
  const notchH = 3.0;
  return Path()
    ..moveTo(r.left, r.top)
    ..lineTo(r.right - cut, r.top)
    ..lineTo(r.right, r.top + cut)
    ..lineTo(r.right, r.bottom)
    ..lineTo(notchX + notchW + notchH, r.bottom)
    ..lineTo(notchX + notchW, r.bottom - notchH)
    ..lineTo(notchX, r.bottom - notchH)
    ..lineTo(notchX - notchH, r.bottom)
    ..lineTo(r.left + low, r.bottom)
    ..lineTo(r.left, r.bottom - low)
    ..close();
}

/// The thick left bar, its lower end cut at 45°.
Path _bar(Rect r) {
  final end = r.top + math.max(14, r.height * .62);
  return Path()
    ..moveTo(r.left + 2.5, r.top + 4)
    ..lineTo(r.left + 7.5, r.top + 4)
    ..lineTo(r.left + 7.5, end - 5)
    ..lineTo(r.left + 2.5, end)
    ..close();
}

/// The solid corner tab along the top-right chamfer.
Path _tab(Rect r) {
  final cut = math.min(16.0, r.shortestSide / 2.8);
  return Path()
    ..moveTo(r.right - cut - 18, r.top)
    ..lineTo(r.right - cut, r.top)
    ..lineTo(r.right, r.top + cut)
    ..lineTo(r.right, r.top + cut + 5)
    ..lineTo(r.right - cut - 2, r.top + 3)
    ..lineTo(r.right - cut - 21, r.top + 3)
    ..close();
}

void _codes(Canvas canvas, Rect r, ChatBubbleColors c, bool light, double t) {
  // Too short for codes beside the corner tab: the bar and tab carry it.
  if (r.width < 110) return;
  // r5: two tiers. The phrase is the brighter line, the code a dimmer one.
  final bright = light
      ? c.edge.withValues(alpha: .7)
      : c.inner!.withValues(alpha: .78);
  final dim = light
      ? c.edge.withValues(alpha: .38)
      : c.inner!.withValues(alpha: .4);
  // One line in two colours, so a mirrored bubble keeps the word order.
  _label(
    canvas,
    'ヨルノコエ',
    Offset(r.left + 12, r.top + 3),
    bright,
    5.4,
    more: [if (r.width >= 150) ('  // ${_decoding('NF-2E7', t)}', dim)],
  );
  // A small barcode under the corner tab (wide bubbles only).
  if (r.width < 120) return;
  final cut = math.min(16.0, r.shortestSide / 2.8);
  var x = r.right - cut - 18;
  final bar = Paint()..color = dim;
  for (var i = 0; i < 9; i++) {
    final w = (i * 7 % 3) * .5 + .6;
    canvas.drawRect(Rect.fromLTWH(x, r.top + 6, w, 4), bar);
    x += w + .9;
  }
}

/// r6 (D472): a faint cyan HUD layer in the margins, under the yellow.
/// Three kinds: a tick ruler down the right edge, a dashed rail along the
/// bottom edge, and a thin corner bracket. All stay within the bubble's
/// padding, and short bubbles drop the ruler and the rail.
void _hud(Canvas canvas, Rect r, ChatBubbleColors c, bool light) {
  final ink = _line(c.inner!.withValues(alpha: light ? .42 : .34), .6);
  final cut = math.min(16.0, r.shortestSide / 2.8);
  // 1) Tick ruler under the corner tab; every fourth tick is longer.
  if (r.height >= 40) {
    final top = r.top + cut + 10;
    final bottom = math.min(r.bottom - 14, top + r.height * .45);
    var i = 0;
    for (var y = top; y <= bottom; y += 3.5) {
      final len = i % 4 == 0 ? 4.0 : 2.0;
      canvas.drawLine(
        Offset(r.right - 2 - len, y),
        Offset(r.right - 2, y),
        ink,
      );
      i++;
    }
  }
  // 2) Dashed rail along the bottom, from the small chamfer to the notch.
  final low = math.min(7.0, r.shortestSide / 6);
  final railStart = r.left + low + 14;
  final railEnd = r.left + r.width * .62 - 12;
  if (railEnd - railStart >= 24) {
    for (var x = railStart; x < railEnd; x += 5) {
      canvas.drawLine(
        Offset(x, r.bottom - 2.4),
        Offset(math.min(x + 2.4, railEnd), r.bottom - 2.4),
        ink,
      );
    }
  }
  // 3) A thin corner bracket in the bottom-right corner.
  canvas.drawPath(
    Path()
      ..moveTo(r.right - 2.5, r.bottom - 8)
      ..lineTo(r.right - 2.5, r.bottom - 2.5)
      ..lineTo(r.right - 8, r.bottom - 2.5),
    _line(c.inner!.withValues(alpha: light ? .5 : .42), .8),
  );
}

void paintNightfallSignal(
  Canvas canvas,
  RRect outline,
  double t,
  ChatBubbleColors c,
) {
  final light = c.edge != c.accent;
  final rim = outline.deflate(1);
  final r = rim.outerRect;
  final shape = nightfallSignalShape(rim);
  final cyan = c.inner!;
  canvas.save();
  canvas.clipPath(shape);
  // r5: scan lines fade from the top toward the bottom.
  for (var y = r.top + 2; y < r.bottom; y += 3) {
    final fade = 1 - (y - r.top) / r.height * .7;
    canvas.drawLine(
      Offset(r.left, y),
      Offset(r.right, y),
      _line(cyan.withValues(alpha: (light ? .045 : .055) * fade), .6),
    );
  }
  canvas.restore();
  // Cyan channel ghost, then the hairline frame.
  canvas
    ..drawPath(
      shape.shift(const Offset(1.2, 1)),
      _line(cyan.withValues(alpha: light ? .45 : .5), .7),
    )
    ..drawPath(
      shape,
      _line(
        (light ? c.edge : c.accent).withValues(alpha: light ? .85 : .7),
        .9,
      ),
    );
  // r6: the faint cyan HUD layer sits under the yellow blocks.
  _hud(canvas, r, c, light);
  // Small solid yellow blocks: the left bar and the corner tab.
  final yellow = Paint()..color = c.accent;
  canvas
    ..drawPath(_bar(r), yellow)
    ..drawPath(_tab(r), yellow);
  if (light) {
    // r5: on a light plate the yellow needs a thin dark edge to stay crisp.
    final edge = _line(c.edge.withValues(alpha: .55), .6);
    canvas
      ..drawPath(_bar(r), edge)
      ..drawPath(_tab(r), edge);
  }
  _codes(canvas, r, c, light, t);
  // r5: a tiny index where the bar's cut end stops.
  if (r.height >= 40) {
    final end = r.top + math.max(14, r.height * .62);
    _label(
      canvas,
      '07',
      Offset(r.left + 2.6, end + 2),
      light ? c.edge.withValues(alpha: .45) : c.accent.withValues(alpha: .6),
      4.6,
    );
  }
  // r5: two small yellow ticks at the ends of the notch.
  final notchX = r.left + r.width * .62;
  final notchW = math.min(22.0, r.width * .18);
  final tick = _line(c.accent, 1.2);
  canvas
    ..drawLine(
      Offset(notchX - 7, r.bottom - .6),
      Offset(notchX - 4, r.bottom - .6),
      tick,
    )
    ..drawLine(
      Offset(notchX + notchW + 4, r.bottom - .6),
      Offset(notchX + notchW + 7, r.bottom - .6),
      tick,
    );
}

/// Moving: two short glitch bursts per cycle (about three frames each):
/// slices of the bar and the frame jump sideways in a red/cyan split, and
/// the micro code scrambles. Still the rest of the time.
void paintNightfallSignalFlow(
  Canvas canvas,
  RRect outline,
  double phase,
  ChatBubbleColors c,
) {
  // r5: the bursts sit at phases .33 and .83, never at the start, so a
  // bubble that just begins to flow does not open with a glitch.
  final local = (phase * 2 + .35) % 1;
  if (local >= .06) return;
  final rim = outline.deflate(1);
  final r = rim.outerRect;
  final shape = nightfallSignalShape(rim);
  final burst = (phase * 2 + .35).floorToDouble();
  final step = (local / .02).floor(); // 0, 1, 2: stepped, not eased
  for (var k = 0; k < 2; k++) {
    final band = r.top + r.height * _hash(burst + k * .37 + step * .11);
    final h = 6 + 7 * _hash(burst * 3 + k);
    final shift = (step.isEven ? 5.0 : -3.5) * (k.isEven ? 1 : -1);
    canvas.save();
    // R1 P1-1: the slice blanks only the side margins (bar and frame), inside
    // the plate, so the text and the time are never covered.
    canvas
      ..save()
      ..clipPath(shape);
    final blank = Paint()..color = c.own.withValues(alpha: .6);
    canvas
      ..drawRect(Rect.fromLTRB(r.left, band, r.left + 12, band + h), blank)
      ..drawRect(Rect.fromLTRB(r.right - 12, band, r.right, band + h), blank)
      ..restore();
    canvas.clipRect(Rect.fromLTRB(r.left - 6, band, r.right + 6, band + h));
    canvas
      ..drawPath(_bar(r).shift(Offset(shift, 0)), Paint()..color = c.accent)
      ..drawPath(
        shape.shift(Offset(shift + 1.5, 0)),
        _line(ChatBubblePalette.signalSplitRed.withValues(alpha: .8), .9),
      )
      ..drawPath(
        shape.shift(Offset(shift - 1.5, 0)),
        _line(c.inner!.withValues(alpha: .85), .9),
      );
    canvas.restore();
  }
  _codes(canvas, r, c, c.edge != c.accent, .2 + step * .3);
}
