import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../design_system/appearance/holiday_decoration_limits.dart';
import '../../design_system/styles/chat_bubble_palette.dart';
import 'chat_bubble_flow.dart';
import 'chat_bubble_skin.dart';

// D1370 (R10 乙): the original chamfered Verdict box, plus the Verdict
// visor's spine language — a heavy steel spine on the avatar side bent 45°
// into a cap, a red seam set inside it, and the far side left open.
const _white = ChatBubblePalette.verdictMetalHighlight;
double _unit(double x) => x.clamp(0.0, 1.0);
Paint _line(Color color, double width, [double alpha = 1, double blur = 0]) {
  final p = Paint()
    ..color = color.withValues(alpha: _unit(alpha))
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.round;
  if (blur > 0) p.maskFilter = HolidayDecorationLimits.mask(blur, 1);
  return p;
}

class VerdictLayers implements ChatBubbleLayers {
  const VerdictLayers();
  static const duration = Duration(milliseconds: 550);
  @override
  Widget body(Widget child, bool other, double progress) =>
      Opacity(opacity: _unit((progress * 550 - 150) / 160), child: child);
  @override
  ({CustomPainter back, CustomPainter surface, CustomPainter front}) plate(
    ChatBubbleSkin skin,
    bool incoming,
    bool first,
    bool dark,
    Animation<double>? entry,
    ValueListenable<double?>? phase,
  ) {
    final data = _Plate(skin, incoming, first, dark);
    return (
      back: _VerdictPainter(data, _Pass.shadow, entry, null),
      surface: _VerdictPainter(data, _Pass.steel, entry, null),
      front: _VerdictPainter(data, _Pass.light, entry, phase),
    );
  }
}

enum _Pass { shadow, steel, light }

class _Plate {
  _Plate(this.skin, this.other, this.first, this.dark);
  final ChatBubbleSkin skin;
  final bool other, first, dark;
  _Frame? frame;
  _Frame resolve(Size size) {
    if (frame?.size != size) frame = _Frame(this, size);
    return frame!;
  }
}

class _VerdictPainter extends CustomPainter {
  _VerdictPainter(this.data, this.pass, this.entry, this.phase)
    : super(repaint: Listenable.merge([entry, phase]));
  final _Plate data;
  final _Pass pass;
  final Animation<double>? entry;
  final ValueListenable<double?>? phase;
  @override
  bool shouldRepaint(_VerdictPainter old) =>
      old.pass != pass ||
      old.entry != entry ||
      old.phase != phase ||
      old.data.skin != data.skin ||
      old.data.first != data.first ||
      old.data.other != data.other ||
      old.data.dark != data.dark;
  @override
  void paint(Canvas c, Size size) {
    if (size.shortestSide < 20) return;
    final g = data.resolve(size);
    final ms = (entry?.value ?? 1) * 550;
    c.save();
    // Incoming bubbles mirror, so the spine always sits on the avatar side.
    if (data.other) {
      c.translate(size.width, 0);
      c.scale(-1, 1);
    }
    switch (pass) {
      case _Pass.shadow:
        g.shadow(c, ms);
      case _Pass.steel:
        g.steel(c, ms);
      case _Pass.light:
        final slot = phase;
        g.light(
          c,
          ms,
          slot is ChatBubbleFlowSlot && !slot.settled ? null : slot?.value,
        );
    }
    c.restore();
  }
}

class _Frame {
  _Frame(this.data, this.size);
  final _Plate data;
  final Size size;
  late final w = size.width, h = size.height;
  late final d = data.skin.decoration(mine: !data.other, first: data.first);
  late final colors = data.dark
      ? ChatBubblePalette.verdictDark
      : ChatBubblePalette.verdictLight;
  late final steelInk = data.dark ? _white : colors.inner;
  late final k = data.other ? .62 : 1.0;
  late final bounds = Offset.zero & size;
  late final radius = d.borderRadius! as BorderRadius;
  // Corner radii seen from the mirrored canvas.
  late final local = data.other
      ? BorderRadius.only(
          topLeft: radius.topRight,
          topRight: radius.topLeft,
          bottomLeft: radius.bottomLeft,
          bottomRight: radius.bottomRight,
        )
      : radius;

  Path shape(double inset, [double cut = 10]) {
    final box = inset == .5 || inset < 0
        ? local.toRRect(bounds.deflate(.5)).inflate(.5 - inset)
        : local.toRRect(bounds).deflate(inset);
    return chatBubbleOutline(box, cut);
  }

  late final outline = shape(.5), rim = shape(.8), inner = shape(3, 8);
  late final shade = d.boxShadow!.first;
  late final track = rim.computeMetrics().first;
  late final start = _start();
  double _start() {
    final point = Offset(w - 5.8, h - 5.8);
    double best = double.infinity, at = 0;
    for (double x = 0; x < track.length; x += 2) {
      final dist =
          (track.getTangentForOffset(x)!.position - point).distanceSquared;
      if (dist < best) {
        best = dist;
        at = x;
      }
    }
    return at;
  }

  Path range(double a, double b) {
    final l = track.length;
    final x = a % l, end = x + b - a;
    final p = track.extractPath(x, math.min(end, l));
    if (end > l) p.addPath(track.extractPath(0, end - l), Offset.zero);
    return p;
  }

  // Diagonal wipe that opens from the red corner.
  void reveal(Canvas c, double u) {
    if (u >= 1) return;
    final reach = (w + h + 24) * u - 10;
    final clip = Path()
      ..moveTo(-14, -14)
      ..lineTo(reach + 14, -14)
      ..lineTo(-14, reach + 14)
      ..close();
    c.clipPath(
      clip.transform(
        (Matrix4.identity()
              ..setEntry(0, 0, -1)
              ..setEntry(1, 1, -1)
              ..setEntry(0, 3, w)
              ..setEntry(1, 3, h))
            .storage,
      ),
    );
  }

  void shadow(Canvas c, double ms) {
    if (ms <= 0) return;
    reveal(c, _unit(ms / 150));
    c.drawPath(
      shape(.5 - shade.spreadRadius),
      Paint()
        ..color = shade.color
        ..maskFilter = HolidayDecorationLimits.mask(
          shade.blurSigma,
          1,
          shade.blurStyle,
        ),
    );
  }

  // The rim fades out towards the open side, like the visor panels.
  late final openMetal = ui.Gradient.linear(
    Offset.zero,
    Offset(w, 0),
    [colors.edge.withValues(alpha: .22), colors.edge, _white],
    [0, .55, 1],
  );
  late final topLight = ui.Gradient.linear(
    Offset(w * .28, 0),
    Offset(w - 30, 0),
    [_white.withValues(alpha: 0), _white.withValues(alpha: .85 * k)],
  );

  void steel(Canvas c, double ms) {
    if (ms <= 0) return;
    final u = _unit(ms / 150);
    c.save();
    reveal(c, u);
    c.save();
    c.clipPath(outline);
    if (data.other) {
      c.translate(w, 0);
      c.scale(-1, 1);
    }
    c.drawRect(
      bounds.inflate(10),
      Paint()..shader = d.gradient!.createShader(bounds.deflate(.5)),
    );
    c.restore();
    c.drawPath(outline, (d.border! as Border).top.toPaint());
    c.drawPath(inner, _line(colors.inner, 1, k));
    c.drawLine(
      Offset(w * .28, 2.4),
      Offset(w - 30, 2.4),
      _line(_white, 1.1, .85 * k)..shader = topLight,
    );
    c.restore();
    final edge = _line(colors.edge, 1.4, k)..shader = openMetal;
    if (u == 1) {
      c.drawPath(rim, edge);
    } else {
      // Entry: the rim traces both ways out of the red corner.
      for (final dir in [-1, 1]) {
        final end = start + dir * u * track.length / 2;
        c.drawPath(range(math.min(start, end), math.max(start, end)), edge);
        final head = track.getTangentForOffset(end % track.length)!.position;
        c.drawCircle(
          head,
          2.1,
          Paint()
            ..color = _white.withValues(alpha: .6 * k)
            ..maskFilter = HolidayDecorationLimits.mask(2, 1),
        );
        c.drawCircle(head, 1.1, Paint()..color = _white);
      }
    }
    c.save();
    reveal(c, u);
    ticks(c);
    c.restore();
    red(c, _unit((ms - 120) / 120));
    spine(c, ms);
  }

  // The original "//" mark beside the red corner.
  void ticks(Canvas c) {
    for (final x in [0.0, 4.0]) {
      final l = w - 30 + x;
      c.drawLine(
        Offset(l, h - 1.4),
        Offset(l + 3, h - 6),
        _line(steelInk, .8, .92 * k),
      );
    }
  }

  void red(Canvas c, double t, {double flash = 0}) {
    if (t <= 0) return;
    c.save();
    // Local origin is the red corner, both axes point into the message.
    c.translate(w, h);
    c.scale(-1, -1);
    const center = 5.8, length = 5.0;
    void slash(double offset, Paint ink) {
      final p = center + offset;
      c.drawLine(
        Offset(p - length * t, p + length * t),
        Offset(p + length * t, p - length * t),
        ink,
      );
    }

    if (flash > 0) {
      slash(0, _line(_white, .95, flash));
    } else {
      slash(0, _line(colors.accent, 3.2, .34 * k, 2.4));
      slash(0, _line(colors.accent, 1.6, k));
      slash(4.5, _line(colors.accent, 1.1, .78 * k));
      slash(math.sqrt2, _line(_white, .6, .95 * k));
    }
    c.restore();
  }

  void partial(Canvas c, Path path, double t, Paint ink) {
    if (t <= 0) return;
    if (t == 1) {
      c.drawPath(path, ink);
      return;
    }
    final m = path.computeMetrics().first;
    c.drawPath(m.extractPath(0, m.length * t), ink);
  }

  late final g = VerdictGeometry(w, h);
  late final spinePath = g.spinePath, seamPath = g.seamPath, capSeam = g.fold;
  late final seamX = g.seamX, seamTop = g.seamTop, seamEnd = g.seamEnd;

  // Visor chat arrival curve: dim, light along the seam, then a sine pulse.
  void seam(Canvas c, double ms) {
    final dim = ms < 120 ? 1 - .85 * ms / 120 : .15;
    final along = _unit((ms - 120) / 252);
    final pulse = ms > 270 && ms < 600
        ? .6 * math.sin(math.pi * (ms - 270) / 330)
        : 0.0;
    final red = colors.accent;
    void run(Path path, double width) {
      if (along < 1) partial(c, path, 1, _line(red, width, dim * k));
      partial(
        c,
        path,
        along,
        _line(red, width * VerdictGeometry.glow, (.32 + .3 * pulse) * k, 2.2),
      );
      partial(c, path, along, _line(red, width, k));
      partial(
        c,
        path,
        along,
        _line(ChatBubblePalette.verdictSeamGlint, .6, (.6 + .4 * pulse) * k),
      );
    }

    run(seamPath, VerdictGeometry.seamW);
    run(capSeam, VerdictGeometry.foldW);
    for (final y in [
      seamTop - VerdictGeometry.tickGap,
      seamEnd + VerdictGeometry.tickGap,
    ]) {
      c.drawLine(
        Offset(seamX - VerdictGeometry.tickReach, y),
        Offset(seamX + .6, y),
        _line(red, 1, along * k),
      );
    }
  }

  void spine(Canvas c, double ms) {
    final t = _unit((ms - 30) / 200);
    if (t <= 0) return;
    partial(
      c,
      spinePath,
      t,
      _line(colors.edge, VerdictGeometry.spineEdge, .9 * k),
    );
    partial(c, spinePath, t, _line(steelInk, VerdictGeometry.spineW, k));
    partial(
      c,
      spinePath,
      t,
      _line(_white, .7, .9 * k)..blendMode = BlendMode.plus,
    );
    // The settled seam is the last entry frame (pulse spent).
    seam(c, ms >= 550 ? 600 : ms);
  }

  void light(Canvas c, double ms, double? phase) {
    final entry = ms < 550;
    if (entry && ms >= 300 && ms < 480) {
      red(c, 1, flash: .9 * (480 - ms) / 180);
    }
    if (entry || phase == null) return;
    // Idle on the shared clock: one short glint runs down the seam.
    final u = (phase - .4) / .1;
    if (u < 0 || u > 1) return;
    final y = seamTop + (seamEnd - seamTop) * u;
    c.drawLine(
      Offset(seamX, math.max(seamTop, y - 6)),
      Offset(seamX, math.min(seamEnd, y + 6)),
      _line(_white, 1.2, math.sin(math.pi * u) * k, 1.2),
    );
  }
}

/// D1370 乙 spine geometry, shared by the painter and the clearance tests so
/// the measured boxes always follow what is drawn (painter-local, outgoing).
class VerdictGeometry {
  VerdictGeometry(this.w, this.h);
  final double w, h;
  static const spineW = 4.2, spineEdge = spineW + 1.4, cap = 34.0;
  static const seamW = 2.6, foldW = 1.8, glow = 2.6, knee = 5.0;
  static const capInset = spineW / 2 + 2.6, foldDrop = 3.0;

  /// Seam ticks reach this far left of the seam; 1px lines.
  static const tickReach = 4.0, tickGap = 3.0;
  late final spineX = w - .5 - spineW / 2, barY = spineW / 2 + .5;
  late final foldY = barY + capInset;
  late final foldStart = spineX - cap + 8;
  late final foldEnd = spineX - knee - capInset * .414;
  late final seamX = spineX - spineW / 2 - 2.6;
  late final seamTop = h * .26, seamEnd = h * .66;
  late final spinePath = Path()
    ..moveTo(spineX - cap, barY)
    ..lineTo(spineX - knee, barY)
    ..lineTo(spineX, knee + barY)
    ..lineTo(spineX, h - 13);
  late final seamPath = Path()
    ..moveTo(seamX, seamTop)
    ..lineTo(seamX, seamEnd);
  late final fold = Path()
    ..moveTo(foldStart, foldY)
    ..lineTo(foldEnd, foldY)
    ..relativeLineTo(foldDrop, foldDrop);
}
