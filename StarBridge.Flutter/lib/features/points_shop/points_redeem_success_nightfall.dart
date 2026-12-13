import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../design_system/styles/points_redeem_success_palette.dart';
import 'points_redeem_success_motion.dart';
import 'points_redeem_success_texture.dart';

/// The bubble's glitch language (r6, D473), on the redeem timeline: quiet at
/// the start, one burst of three 100 ms steps right before the close, the
/// reveal, and one more burst as it settles. Nothing moves in between and
/// everything is over by 1.8 s, so the final frame is clean.
const nightfallGlitchBursts = [(1000.0, 1300.0), (1500.0, 1800.0)];

/// The two slices of the current step as (top 0..1, height px, shift px), in
/// the bubble's sizes (6–13 px high; even steps 5 px right, odd steps 3.5 px
/// left, the second slice the other way). Empty outside a burst.
List<(double, double, double)> nightfallGlitchSlices(double ms) {
  for (final (index, (start, end)) in nightfallGlitchBursts.indexed) {
    if (ms < start || ms >= end) continue;
    final step = ((ms - start) / 100).floor().clamp(0, 2);
    final random = math.Random(4211 + index * 17 + step);
    final shift = step.isEven ? 5.0 : -3.5;
    return [
      for (var i = 0; i < 2; i++)
        (
          random.nextDouble() * 0.9,
          6 + 7 * random.nextDouble(),
          i == 0 ? shift : -shift,
        ),
    ];
  }
  return const [];
}

/// Whether [ms] is inside a glitch burst.
bool nightfallGlitchAt(double ms) => nightfallGlitchSlices(ms).isNotEmpty;

/// 夜幕之声's redeem frame (D459 "B 示波线"), on the shared 2.8 s timeline.
///
/// The members module's cut plate, black. A record lamp lights at the top
/// centre; from 0.18 s a yellow neon tube traces the outline from there both
/// ways while a spectrum rises along the bottom edge. At 1.30 s the tube
/// closes white-hot, a cyan echo of the outline is thrown out and pulled back,
/// and a thin, sharp oscilloscope line shoots from the lamp along the top edge,
/// damps out and merges into the tube. Then the corner clamps lock, the left
/// spine meter fills and the spectrum calms to a low row under the buttons.
/// Geometry is in the preview's 420 × 330 card units.
void paintNightfallRedeemFrame(
  Canvas canvas,
  Rect base,
  PointsRedeemSuccessMotion motion,
) {
  _NightfallFrame(canvas, base.inflate(2), motion).paint();
}

class _NightfallFrame {
  _NightfallFrame(this.canvas, this.bounds, this.motion)
    : unit = math.min(bounds.width / 420, bounds.height / 330);

  static const _yellow = PointsRedeemSuccessPalette.nightfallYellow;
  static const _cyan = PointsRedeemSuccessPalette.nightfallCyan;
  static const _core = PointsRedeemSuccessPalette.nightfallCore;
  static const _white = PointsRedeemSuccessPalette.impactWhite;
  static const _splitRed = PointsRedeemSuccessPalette.nightfallSplitRed;

  final Canvas canvas;
  final Rect bounds;
  final PointsRedeemSuccessMotion motion;
  final double unit;

  double get _cut => 22 * unit;
  double get _ms => motion.ms;

  /// Zero before the hit, one at 1.30 s, gone 110 ms later: the white-hot close.
  double get _flash =>
      motion.phase(
        1270,
        PointsRedeemSuccessMotion.impactMs,
        Curves.easeInQuad,
      ) *
      (1 - motion.phase(1300, 1410, Curves.easeOutCubic));

  void paint() {
    final outline = _path(_outlinePoints(bounds), close: true);
    canvas.drawPath(
      outline,
      Paint()..color = PointsRedeemSuccessPalette.nightfallBlack,
    );
    if (motion.progress == 0) return;
    paintRedeemSuccessTexture(canvas, bounds, outline, motion);
    _spectrum();
    _tube();
    _echo();
    _settle(outline);
    _lamp();
    _scope();
    _glitch(outline);
  }

  /// Each slice first covers its band with the plate (60 %), then redraws
  /// the yellow tube and a solid yellow bar shifted, with the outline split
  /// red (+1.5) and cyan (-1.5). The bubble's pixel sizes scale with the card.
  void _glitch(Path outline) {
    for (final (top, height, shift) in nightfallGlitchSlices(_ms)) {
      final band = Rect.fromLTWH(
        bounds.left - 12 * unit,
        bounds.top + top * bounds.height,
        bounds.width + 24 * unit,
        height * unit,
      );
      final dx = shift * unit;
      canvas.save();
      canvas.clipRect(band);
      canvas.drawRect(
        band,
        Paint()
          ..color = PointsRedeemSuccessPalette.nightfallBlack.withValues(
            alpha: 0.6,
          ),
      );
      canvas.drawPath(
        outline.shift(Offset(dx, 0)),
        _stroke(_yellow, 2.6 * unit),
      );
      // the solid yellow bar, a third of the width, thrown sideways with it
      final from = (top * 7.3) % 0.6;
      canvas.drawRect(
        Rect.fromLTWH(
          bounds.left + bounds.width * (0.05 + from) + dx,
          band.top + band.height * 0.2,
          bounds.width * 0.32,
          band.height * 0.6,
        ),
        Paint()..color = _yellow,
      );
      canvas.drawPath(
        outline.shift(Offset(dx + 1.5 * unit, 0)),
        _stroke(_splitRed.withValues(alpha: 0.8), 0.9 * unit),
      );
      canvas.drawPath(
        outline.shift(Offset(dx - 1.5 * unit, 0)),
        _stroke(_cyan.withValues(alpha: 0.85), 0.9 * unit),
      );
      canvas.restore();
    }
  }

  List<Offset> _outlinePoints(Rect r) => [
    Offset(r.center.dx, r.top),
    Offset(r.right - _cut, r.top),
    Offset(r.right, r.top + _cut),
    Offset(r.right, r.bottom),
    Offset(r.left + _cut * 0.6, r.bottom),
    Offset(r.left, r.bottom - _cut * 0.6),
    Offset(r.left, r.top),
  ];

  void _tube() {
    final sweep = motion.phase(
      180,
      PointsRedeemSuccessMotion.impactMs,
      Curves.easeInQuad,
    );
    if (sweep == 0) return;
    final flash = _flash;
    final rest = motion.phase(
      PointsRedeemSuccessMotion.impactEndMs,
      PointsRedeemSuccessMotion.settleMs,
    );
    final hot = Color.lerp(_yellow, _white, flash)!;
    final p = _outlinePoints(bounds);
    final halves = [
      [p[0], p[1], p[2], p[3], p[4]],
      [p[0], p[6], p[5], p[4]],
    ];
    for (final half in halves) {
      final metric = _path(half).computeMetrics().single;
      final end = metric.length * sweep;
      final part = metric.extractPath(0, end);
      _glowStroke(part, hot, 0.95 - 0.35 * rest, (1.6 + 3.4 * flash) * unit);
      if (sweep < 1) {
        final head = metric.getTangentForOffset(end)!.position;
        canvas.drawCircle(
          head,
          11 * unit,
          Paint()..color = _yellow.withValues(alpha: 0.25),
        );
        canvas.drawCircle(head, 5 * unit, Paint()..color = _core);
      }
    }
  }

  void _echo() {
    final alpha =
        motion.phase(1270, 1300) *
        (1 - motion.phase(1300, 1540, Curves.easeOutCubic));
    if (alpha > 0) {
      final spread = motion.phase(1300, 1410, Curves.easeOutCubic);
      final rebound =
          1 - motion.phase(1410, PointsRedeemSuccessMotion.impactEndMs);
      final echo = _path(
        _outlinePoints(bounds.inflate((10 + 6 * spread) * rebound * unit)),
        close: true,
      );
      canvas.drawPath(
        echo,
        _stroke(_cyan.withValues(alpha: 0.7 * alpha), 1.5 * unit),
      );
    }
    final flash = _flash;
    if (flash > 0) {
      canvas.drawPath(
        _path(_outlinePoints(bounds), close: true),
        _stroke(_white.withValues(alpha: 0.5 * flash), unit),
      );
    }
  }

  void _spectrum() {
    final sweep = motion.phase(
      180,
      PointsRedeemSuccessMotion.impactMs,
      Curves.easeInQuad,
    );
    if (sweep == 0) return;
    // after the hit the row calms right down so it sits under the buttons
    final calm = motion.phase(
      PointsRedeemSuccessMotion.impactEndMs,
      PointsRedeemSuccessMotion.settleMs,
    );
    final flash = _flash;
    const n = 34;
    final floor = bounds.bottom - 5 * unit;
    final alpha = 0.75 * math.min(1.0, sweep * 3) * (1 - 0.35 * calm);
    for (var i = 0; i < n; i++) {
      final f = (i + 0.5) / n;
      final v =
          (0.35 + 0.65 * math.sin(i * 0.55 + _ms * 0.006).abs()) *
          (1 - (f - 0.5).abs() * 0.9);
      final h =
          (46 * v * sweep * (1 - 0.88 * calm) * (1 + 0.5 * flash) + 2) * unit;
      final x = bounds.left + 30 * unit + f * (bounds.width - 60 * unit);
      canvas.drawRect(
        Rect.fromLTRB(x - 2.4 * unit, floor - h, x + 2.4 * unit, floor),
        Paint()
          ..color = (i % 8 == 3 ? _yellow : _cyan).withValues(alpha: alpha),
      );
    }
  }

  void _settle(Path outline) {
    final lock = motion.phase(1490, PointsRedeemSuccessMotion.settleMs);
    if (lock == 0) return;
    final clamp = Paint()..color = _yellow.withValues(alpha: lock);
    for (final (x, y, side) in [
      (bounds.left, bounds.top + 40 * unit, -1.0),
      (bounds.right, bounds.top + 40 * unit, 1.0),
      (bounds.left, bounds.bottom - 30 * unit, -1.0),
      (bounds.right, bounds.bottom - 30 * unit, 1.0),
    ]) {
      final outer = x + side * 6 * unit;
      canvas.drawRect(
        Rect.fromLTRB(
          math.min(x, outer),
          y - 4 * unit,
          math.max(x, outer),
          y + 4 * unit,
        ),
        clamp,
      );
    }
    // the spine meter on the left edge fills from the bottom
    const segments = 16;
    final top = bounds.top + 60 * unit;
    final bottom = bounds.bottom - 30 * unit;
    final pitch = (bottom - top) / segments;
    for (var s = 0; s < segments; s++) {
      final on = s < segments * lock * 0.85;
      final y = bottom - (s + 1) * pitch;
      canvas.drawRect(
        Rect.fromLTWH(bounds.left + 8 * unit, y, 5 * unit, pitch * 0.64),
        Paint()
          ..color = (s > 12 ? _yellow : _cyan).withValues(
            alpha: on ? 0.9 : 0.12,
          ),
      );
    }
    canvas.drawPath(
      outline,
      _stroke(_cyan.withValues(alpha: 0.22 * lock), unit),
    );
  }

  void _lamp() {
    final node = motion.phase(70, 170);
    if (node == 0) return;
    final c = Offset(bounds.center.dx, bounds.top + 2 * unit);
    canvas.drawCircle(
      c,
      2.6 * unit,
      Paint()..color = _yellow.withValues(alpha: node),
    );
    canvas.drawCircle(
      c,
      6 * unit,
      _stroke(_cyan.withValues(alpha: 0.6 * node), unit),
    );
  }

  /// The oscilloscope line: shoots out both ways from the lamp on the hit,
  /// its swing damping out (230 ms) until it lies flat in the tube.
  void _scope() {
    final shoot = motion.phase(1280, 1460, Curves.easeOutCubic);
    if (shoot == 0) return;
    final damp = math.exp(
      -math.max(0, _ms - PointsRedeemSuccessMotion.impactMs) / 230,
    );
    if (damp < 0.01) return;
    final cx = bounds.center.dx;
    final y0 = bounds.top + unit;
    final half = bounds.width / 2 - 26 * unit;
    final line = <Offset>[];
    const steps = 220;
    for (var j = 0; j <= steps; j++) {
      final u = -1 + 2 * j / steps;
      if (u.abs() > shoot) continue;
      final env = math.pow(1 - u.abs(), 1.4) * damp;
      final swing =
          15 *
          env *
          math.sin(u * 46 + _ms * 0.03) *
          (0.6 + 0.4 * math.sin(u * 9));
      line.add(Offset(cx + u * half, y0 - swing * unit));
    }
    if (line.length > 1) {
      canvas.drawPoints(
        ui.PointMode.polygon,
        line.map((p) => Offset(p.dx, y0 + (p.dy - y0) * 0.55)).toList(),
        _stroke(_cyan.withValues(alpha: 0.45 * damp), unit),
      );
      canvas.drawPoints(
        ui.PointMode.polygon,
        line,
        _stroke(_core.withValues(alpha: 0.95 * math.min(1.0, damp * 3)), unit),
      );
    }
    if (shoot < 1) {
      for (final side in [-1.0, 1.0]) {
        canvas.drawCircle(
          Offset(cx + side * shoot * half, y0),
          2.5 * unit,
          Paint()..color = _core,
        );
      }
    }
  }

  void _glowStroke(Path path, Color color, double alpha, double width) {
    canvas.drawPath(
      path,
      _stroke(color.withValues(alpha: 0.28 * alpha), width * 4)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 * unit),
    );
    canvas.drawPath(path, _stroke(color.withValues(alpha: alpha), width));
  }

  static Path _path(List<Offset> points, {bool close = false}) =>
      Path()..addPolygon(points, close);

  static Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.miter;
}
