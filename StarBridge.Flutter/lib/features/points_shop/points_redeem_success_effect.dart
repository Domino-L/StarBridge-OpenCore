import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../design_system/styles/points_redeem_success_palette.dart';

import 'points_redeem_success_motion.dart';
import 'points_redeem_success_nightfall.dart';
import 'points_redeem_success_texture.dart';

export 'points_redeem_success_motion.dart';

enum PointsRedeemSuccessFrame { standard, nightshade, verdict, nightfall }

/// Paints the card behind its content, with room for the moving border.
class PointsRedeemSuccessPainter extends CustomPainter {
  const PointsRedeemSuccessPainter({
    required this.effect,
    required this.progress,
    required this.scheme,
  });

  static const margin = 13.0;

  final PointsRedeemSuccessEffect? effect;
  final double progress;
  final ColorScheme scheme;
  PointsRedeemSuccessMotion get motion =>
      PointsRedeemSuccessMotion(effect, progress);

  PointsRedeemSuccessFrame get frame => switch (effect) {
    null => PointsRedeemSuccessFrame.standard,
    PointsRedeemSuccessEffect.nightshade => PointsRedeemSuccessFrame.nightshade,
    PointsRedeemSuccessEffect.verdict => PointsRedeemSuccessFrame.verdict,
    PointsRedeemSuccessEffect.nightfall => PointsRedeemSuccessFrame.nightfall,
  };

  static double contentOpacity(
    PointsRedeemSuccessEffect? effect,
    double progress,
  ) => PointsRedeemSuccessMotion(effect, progress).contentOpacity;

  @override
  void paint(Canvas canvas, Size size) {
    final base = (Offset.zero & size).deflate(margin);
    switch (frame) {
      case PointsRedeemSuccessFrame.standard:
        final outline = Path()..addRRect(RRect.fromRectXY(base, 14, 14));
        canvas.drawPath(outline, Paint()..color = scheme.surface);
        canvas.drawPath(outline, _stroke(scheme.outlineVariant));
      case PointsRedeemSuccessFrame.nightshade:
        _nightshade(canvas, base);
      case PointsRedeemSuccessFrame.verdict:
        _verdict(canvas, base);
      case PointsRedeemSuccessFrame.nightfall:
        paintNightfallRedeemFrame(canvas, base, motion);
    }
  }

  void _nightshade(Canvas canvas, Rect base) {
    const black = PointsRedeemSuccessPalette.nightBlack;
    const red = PointsRedeemSuccessPalette.nightRed;
    const gray = PointsRedeemSuccessPalette.nightGray;
    const white = PointsRedeemSuccessPalette.nightWhite;
    final bounds = base.inflate(2);
    final unit = math.min(bounds.width / 420, bounds.height / 330);
    // NightDrawPlate: equal x/y offsets make the shoulders 45 degrees.
    final topCut = 20 * unit;
    final bottomCut = 10 * unit;
    final outline = _outline(bounds, topCut, bottomCut);
    canvas.drawPath(outline, Paint()..color = black);
    if (progress == 0) return;

    paintRedeemSuccessTexture(canvas, bounds, outline, motion);
    final lock = motion.nightRimLock;
    final brackets = motion.phase(1490, PointsRedeemSuccessMotion.settleMs);
    final sweep = motion.nightSweep;
    final trace = motion.nightTrace;
    final impact = motion.impact;
    final hot = Color.lerp(
      red,
      PointsRedeemSuccessPalette.impactWhite,
      impact,
    )!;
    if (impact > 0) {
      final spread = motion.phase(1300, 1410, Curves.easeOutCubic);
      final rebound = 1 - motion.phase(1410, 1460);
      final echoAlpha =
          motion.phase(1270, 1300) *
          (1 - motion.phase(1300, 1460, Curves.easeOutQuad));
      final echo = _outline(
        bounds.inflate((10 + 5 * spread) * rebound),
        topCut,
        bottomCut,
      );
      canvas.drawPath(
        echo,
        _stroke(red.withValues(alpha: 0.22 * echoAlpha), 5),
      );
      canvas.drawPath(
        echo,
        _stroke(hot.withValues(alpha: 0.75 * echoAlpha), 1.4),
      );
    }
    if (sweep > 0 && trace > 0) {
      final metric = outline.computeMetrics().single;
      final end = metric.length * sweep;
      final rim = sweep == 1 ? outline : metric.extractPath(0, end);
      final head = metric.extractPath(math.max(0, end - 104 * unit), end);
      const glow = PointsRedeemSuccessPalette.nightTransitionGlow;
      // Keep the outline visible behind the visor's brighter travelling rim.
      canvas.drawPath(
        rim,
        _stroke(
          glow.withValues(alpha: 0.12 * trace + 0.22 * impact),
          (9 + 5 * impact) * unit,
        ),
      );
      canvas.drawPath(
        rim,
        _stroke(
          hot.withValues(alpha: 0.64 * trace + 0.36 * impact),
          (1.6 + 2.4 * impact) * unit,
        ),
      );
      canvas.drawPath(
        head,
        _stroke(glow.withValues(alpha: 0.22 * trace), 9 * unit),
      );
      canvas.drawPath(
        head,
        _stroke(red.withValues(alpha: 0.90 * trace), 1.6 * unit),
      );
    }

    // NightBracket and NightDrawFrame: two legs, with the red top bracket
    // using NightLitLine's deep-red halo, red halo and 1.6-unit core.
    for (final side in [1.0, -1.0]) {
      canvas.save();
      canvas.translate(side == 1 ? bounds.left : bounds.right, bounds.top);
      canvas.scale(side * unit, unit);
      final height = bounds.height / unit;
      final halfWidth = bounds.width / (2 * unit);
      final shoulder = (1 - brackets) * 3;
      final top = Offset(-3 - shoulder, -2 - shoulder);
      final bottom = Offset(-3 - shoulder, height + 2 + shoulder);
      final topBracket = Path()
        ..moveTo(top.dx + 18, top.dy)
        ..lineTo(top.dx, top.dy)
        ..lineTo(top.dx, top.dy + 10);
      final bottomBracket = Path()
        ..moveTo(bottom.dx + 14, bottom.dy)
        ..lineTo(bottom.dx, bottom.dy)
        ..lineTo(bottom.dx, bottom.dy - 8);
      final topAlpha = 0.95 * brackets;
      canvas.drawPath(
        topBracket,
        _stroke(
          PointsRedeemSuccessPalette.nightDeepRed.withValues(
            alpha: topAlpha * 0.55 * 0.22,
          ),
          11,
        ),
      );
      canvas.drawPath(
        topBracket,
        _stroke(red.withValues(alpha: topAlpha * 0.55 * 0.30), 5.5),
      );
      canvas.drawPath(
        topBracket,
        _stroke(red.withValues(alpha: topAlpha), 1.6),
      );
      canvas.drawPath(
        bottomBracket,
        _stroke(gray.withValues(alpha: 0.70 * brackets), 1.2),
      );

      // Carry the graphite rim through the cut so the plate corners remain
      // legible against the scrim as the separately drawn brackets lock.
      final rim = _stroke(gray.withValues(alpha: 0.65 * lock));
      canvas.drawLine(Offset(topCut / unit, 0), Offset(0, topCut / unit), rim);
      canvas.drawLine(
        Offset(0, height - bottomCut / unit),
        Offset(bottomCut / unit, height),
        rim,
      );

      // NightDashLine, plus the cold graphite side rim and red major ticks.
      for (final (start, end, y, alpha) in [
        (28.0, halfWidth - 15, -2.0, 0.70),
        (20.0, halfWidth * 0.9, height + 2, 0.55),
      ]) {
        for (var x = start; x < end; x += 12) {
          canvas.drawLine(
            Offset(x, y),
            Offset(math.min(x + 9, end), y),
            _stroke(
              gray.withValues(alpha: alpha * lock * (end - x) / (end - start)),
            ),
          );
        }
      }
      canvas.drawLine(
        const Offset(0, 20),
        Offset(0, height - 10),
        _stroke(gray.withValues(alpha: 0.65 * lock)),
      );
      var tick = 0;
      for (var y = 18.0; y < height - 10; y += 12, tick++) {
        final major = tick % 5 == 0;
        canvas.drawLine(
          Offset(0, y),
          Offset(major ? 7 : 4, y),
          _stroke(
            (major ? red : gray).withValues(
              alpha: (major ? 0.72 : 0.48) * lock,
            ),
            major ? 0.9 : 0.8,
          ),
        );
      }
      canvas.restore();
    }

    final node = motion.phase(70, 170);
    final center = Offset(bounds.center.dx, bounds.top + 3 * unit);
    // NightHexagon: radius 7.5 with the renderer's flat-top ratios.
    final radius = 7.5 * unit;
    final hex = _polygon(
      [
        const Offset(-1, 0),
        const Offset(-0.5, -0.866),
        const Offset(0.5, -0.866),
        const Offset(1, 0),
        const Offset(0.5, 0.866),
        const Offset(-0.5, 0.866),
      ].map((point) => center + point * radius).toList(),
    );
    if (impact > 0) {
      canvas.drawCircle(
        center,
        radius + 22 * unit * impact,
        _stroke(red.withValues(alpha: 0.48 * impact), 5 * unit),
      );
      canvas.drawPath(
        hex,
        _stroke(red.withValues(alpha: 0.55 * impact), 7 * unit),
      );
    }
    canvas.drawPath(
      hex,
      Paint()
        ..color = Color.lerp(
          black,
          red,
          0.82 * impact,
        )!.withValues(alpha: node),
    );
    canvas.drawPath(
      hex,
      _stroke(hot.withValues(alpha: node), (1.2 + 1.8 * impact) * unit),
    );
    canvas.drawLine(
      center - Offset(4 * unit, 0),
      center + Offset(4 * unit, 0),
      _stroke(
        Color.lerp(
          white,
          hot,
          impact,
        )!.withValues(alpha: 0.76 * node + 0.24 * impact),
        (1.3 + impact) * unit,
      ),
    );
  }

  void _verdict(Canvas canvas, Rect base) {
    final bounds = base.inflate(2);
    final unit = math.min(bounds.width / 420, bounds.height / 330);
    final outline = _outline(bounds, 13 * unit, 13 * unit);
    canvas.drawPath(
      outline,
      Paint()..color = PointsRedeemSuccessPalette.verdictPlate,
    );
    if (progress == 0) return;
    paintRedeemSuccessTexture(canvas, bounds, outline, motion);
    _VerdictFrame(canvas, bounds, motion).draw();
    final sweep = motion.phase(1270, 1460, Curves.linear);
    if (sweep > 0 && sweep < 1) {
      canvas.save();
      canvas.clipPath(outline);
      final head = bounds.left + bounds.width * sweep;
      final from = Offset(head - 105, bounds.center.dy);
      final to = Offset(head, bounds.center.dy);
      final alpha = math.sin(math.pi * sweep);
      for (final (color, width, opacity) in [
        (PointsRedeemSuccessPalette.verdictCore, 16.0, 0.22),
        (PointsRedeemSuccessPalette.verdictRed, 5.0, 0.44),
        (PointsRedeemSuccessPalette.impactWhite, 1.4, 0.95),
      ]) {
        canvas.drawLine(
          from,
          to,
          Paint()
            ..strokeWidth = width
            ..shader = ui.Gradient.linear(from, to, [
              color.withValues(alpha: 0),
              color.withValues(alpha: opacity * alpha),
            ]),
        );
      }
      canvas.restore();
    }
  }

  // The contour starts at the top node so the trace follows it clockwise.
  static Path _outline(Rect bounds, double topCut, double bottomCut) =>
      _polygon([
        Offset(bounds.center.dx, bounds.top),
        Offset(bounds.right - topCut, bounds.top),
        Offset(bounds.right, bounds.top + topCut),
        Offset(bounds.right, bounds.bottom - bottomCut),
        Offset(bounds.right - bottomCut, bounds.bottom),
        Offset(bounds.left + bottomCut, bounds.bottom),
        Offset(bounds.left, bounds.bottom - bottomCut),
        Offset(bounds.left, bounds.top + topCut),
        Offset(bounds.left + topCut, bounds.top),
      ]);

  static Path _polygon(List<Offset> points) => Path()..addPolygon(points, true);

  static Paint _stroke(Color color, [double width = 1]) => Paint()
    ..color = color
    ..strokeWidth = width
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.bevel;

  @override
  bool shouldRepaint(PointsRedeemSuccessPainter oldDelegate) =>
      oldDelegate.effect != effect ||
      oldDelegate.progress != progress ||
      oldDelegate.scheme != scheme;
}

class _VerdictFrame {
  _VerdictFrame(this.canvas, Rect bounds, this.motion)
    : unit = math.min(bounds.width / 420, bounds.height / 330),
      bounds = bounds;

  final Canvas canvas;
  final Rect bounds;
  final double unit;
  final PointsRedeemSuccessMotion motion;

  void draw() {
    final span = bounds.width / (2 * unit);
    final height = bounds.height / unit;
    final travel = 150 * bounds.height / (1080 * unit);
    for (final side in [1.0, -1.0]) {
      canvas.save();
      canvas.translate(side == 1 ? bounds.left : bounds.right, bounds.top);
      canvas.scale(side * unit, unit);
      _members(span, height, travel);
      canvas.restore();
    }
  }

  // VerdictVisorFrame.VerdictMembers, reflected at the card's center.
  void _members(double span, double bottom, double travel) {
    const cut = 13.0;
    const shoulderEnd = 43.0;
    final footStart = bottom - 34;
    final waist = ((footStart - shoulderEnd) * 0.26).clamp(44.0, 96.0);
    final waistTop = (shoulderEnd + footStart - waist) / 2;
    final waistBottom = waistTop + waist;
    final shoulder = (span * 0.27).clamp(74.0, 124.0);
    final foot = (span * 0.24).clamp(64.0, 106.0);
    final detail = motion.phase(1460, PointsRedeemSuccessMotion.settleMs);
    _line(
      Offset(0, shoulderEnd),
      Offset(0, footStart),
      PointsRedeemSuccessPalette.verdictWhite,
      0.82 * detail,
      1.15,
    );
    _line(
      Offset(3.4, shoulderEnd - 3),
      Offset(3.4, footStart + 3),
      PointsRedeemSuccessPalette.verdictChannel,
      0.76 * detail,
      0.9,
    );
    _path(
      [
        const Offset(-3, 23),
        const Offset(-9, 29),
        Offset(-9, waistTop - 10),
        Offset(-15, waistTop - 4),
        Offset(-15, waistBottom + 4),
        Offset(-9, waistBottom + 10),
        Offset(-9, bottom - 25),
        Offset(-3, bottom - 19),
      ],
      PointsRedeemSuccessPalette.verdictGray,
      0.66 * detail,
      0.9,
    );
    final waistCenter = (waistTop + waistBottom) / 2;
    _line(
      Offset(-15, waistCenter),
      Offset(-7, waistCenter),
      PointsRedeemSuccessPalette.verdictGray,
      0.62 * detail,
      0.9,
    );
    _rim(0, shoulder, span, 1, detail);
    _rim(bottom, foot, span, -1, detail);

    _piece(
      index: 0,
      travel: travel,
      outside: const Offset(-1, -1),
      armour: [
        Offset(shoulder, 0),
        const Offset(cut, 0),
        const Offset(0, cut),
        const Offset(0, shoulderEnd),
      ],
      seam: [
        Offset(shoulder - 4, 3.4),
        const Offset(14.4, 3.4),
        const Offset(3.4, 14.4),
        const Offset(3.4, shoulderEnd - 3),
      ],
      notches: [
        Offset(shoulder - 18, 0),
        Offset(shoulder - 24, 0),
        const Offset(0, shoulderEnd - 13),
      ],
      notch: const Offset(-4.7, -4.7),
      thickness: 5,
    );
    _piece(
      index: 1,
      travel: travel,
      outside: const Offset(-1, 0),
      armour: [
        Offset(0, waistTop),
        Offset(-3, waistTop + 3),
        Offset(-3, waistBottom - 3),
        Offset(0, waistBottom),
      ],
      seam: [
        Offset(3.4, waistTop + 3),
        Offset(0.4, waistTop + 6),
        Offset(0.4, waistBottom - 6),
        Offset(3.4, waistBottom - 3),
      ],
      notches: [Offset(-3, waistTop + 12), Offset(-3, waistBottom - 12)],
      notch: const Offset(-4.7, -4.7),
      alternateNotch: true,
      thickness: 5,
    );
    _piece(
      index: 2,
      travel: travel,
      outside: const Offset(-1, 1),
      armour: [
        Offset(0, footStart),
        Offset(0, bottom - cut),
        Offset(cut, bottom),
        Offset(foot, bottom),
      ],
      seam: [
        Offset(3.4, footStart + 3),
        Offset(3.4, bottom - 14.4),
        Offset(14.4, bottom - 3.4),
        Offset(foot - 4, bottom - 3.4),
      ],
      notches: [Offset(foot - 18, bottom)],
      notch: const Offset(-4.2, 4.2),
      thickness: 4.4,
    );
    _line(
      const Offset(15, -4),
      const Offset(23, -4),
      PointsRedeemSuccessPalette.verdictCool,
      detail,
      1.4,
    );
  }

  // VerdictMembers.Rim and VerdictTail.
  void _rim(double y, double reach, double span, double down, double detail) {
    final lineEnd = math.max(reach + 29, span * 0.73);
    _fade(
      Offset(reach - 3, y),
      Offset(lineEnd, y),
      PointsRedeemSuccessPalette.verdictWhite,
      0.8 * detail,
    );
    _line(
      Offset(reach + 13, y - 2 * down),
      Offset(reach + 17, y + 2 * down),
      PointsRedeemSuccessPalette.verdictGray,
      0.7 * detail,
      1,
    );
    final innerY = y + 6 * down;
    final end = math.max(reach + 20, span * 0.59);
    _path(
      [Offset(6, y + 33 * down), Offset(6, y + 13 * down), Offset(13, innerY)],
      PointsRedeemSuccessPalette.verdictInner,
      0.92 * detail,
      1,
    );
    _fade(
      Offset(13, innerY),
      Offset(end, innerY),
      PointsRedeemSuccessPalette.verdictInner,
      0.92 * detail,
      0.43 * detail,
    );
    _path(
      [
        Offset(end, innerY),
        Offset(end + 5, innerY + 5 * down),
        Offset(end + 12, innerY + 5 * down),
      ],
      PointsRedeemSuccessPalette.verdictInner,
      0.65 * detail,
      0.9,
    );
    _line(
      Offset(end + 8, innerY + 3 * down),
      Offset(end + 14, innerY + 3 * down),
      PointsRedeemSuccessPalette.verdictInner,
      0.65 * 0.65 * detail,
      0.9,
    );
  }

  // Each successive armour segment has a shorter accelerating approach.
  void _piece({
    required int index,
    required double travel,
    required Offset outside,
    required List<Offset> armour,
    required List<Offset> seam,
    required List<Offset> notches,
    required Offset notch,
    required double thickness,
    bool alternateNotch = false,
  }) {
    final (entry, seat) = switch (index) {
      0 => (180.0, 1010.0),
      1 => (540.0, 1160.0),
      _ => (920.0, PointsRedeemSuccessMotion.impactMs),
    };
    final approach = motion.phase(entry, seat, Curves.linear);
    final alpha = _smooth(approach / 0.18);
    final flash = motion.impact;
    final heat = motion.phase(1270, 1400, Curves.easeOutQuad);
    _seam(
      index == 2 && heat < 1 ? seam.reversed.toList() : seam,
      motion.phase(1240, 1300),
      heat,
      flash,
      fromMiddle: index == 1,
      strength: index == 1 ? 0.94 : 1,
    );
    if (alpha == 0) return;
    final offset =
        outside /
        outside.distance *
        (travel * (1 - Curves.easeInCubic.transform(approach)));
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    _armour(armour, outside, thickness, alpha);
    for (final (i, start) in notches.indexed) {
      final end =
          start +
          (alternateNotch && i == 1 ? Offset(notch.dx, -notch.dy) : notch);
      _line(
        start,
        end,
        PointsRedeemSuccessPalette.verdictDark,
        0.95 * alpha,
        1.25,
      );
      _line(start, end, PointsRedeemSuccessPalette.verdictRed, 0.35 * flash, 8);
      _line(start, end, PointsRedeemSuccessPalette.verdictCore, flash, 1.8);
    }
    canvas.restore();
  }

  // VerdictPaintArmour: offset the open path with miters and trim each end
  // along its tangent. The outer strip is the renderer's 1.6-unit bevel.
  void _armour(
    List<Offset> inner,
    Offset outside,
    double thickness,
    double alpha,
  ) {
    final tangents = <Offset>[];
    final normals = <Offset>[];
    for (var i = 1; i < inner.length; i++) {
      final segment = inner[i] - inner[i - 1];
      final tangent = segment / segment.distance;
      final normal = Offset(-tangent.dy, tangent.dx);
      tangents.add(tangent);
      normals.add(_dot(normal, outside) < 0 ? -normal : normal);
    }
    List<Offset> offset(double distance) => [
      inner.first + (normals.first + tangents.first) * distance,
      for (var i = 1; i < inner.length - 1; i++)
        inner[i] +
            (normals[i - 1] + normals[i]) *
                (distance / (1 + _dot(normals[i - 1], normals[i]))),
      inner.last + (normals.last - tangents.last) * distance,
    ];
    final face = offset(thickness);
    final back = offset(thickness + 1.6);
    final glow = offset(thickness / 2);
    _path(glow, PointsRedeemSuccessPalette.verdictCool, 0.05 * alpha, 18);
    _path(glow, PointsRedeemSuccessPalette.verdictCool, 0.12 * alpha, 8);
    _fill(
      [...face, ...back.reversed],
      PointsRedeemSuccessPalette.verdictBevel,
      alpha,
    );
    _path(back, PointsRedeemSuccessPalette.verdictDark, 0.9 * alpha, 0.85);
    _fill(
      [...inner, ...face.reversed],
      Color.lerp(
        PointsRedeemSuccessPalette.verdictWhite,
        PointsRedeemSuccessPalette.impactWhite,
        motion.impact,
      )!,
      alpha,
    );
    _path(face, PointsRedeemSuccessPalette.verdictCool, 0.9 * alpha, 0.7);
  }

  // VerdictSeam and VerdictMotionSeam use the same nested stroke widths.
  void _seam(
    List<Offset> points,
    double alpha,
    double lit,
    double flash, {
    required double strength,
    required bool fromMiddle,
  }) {
    if (alpha == 0) return;
    final path = Path()..addPolygon(points, false);
    void stroke(Path path, Color color, double opacity, double width) {
      canvas.drawPath(
        path,
        PointsRedeemSuccessPainter._stroke(
          color.withValues(alpha: opacity),
          width,
        ),
      );
    }

    final seamOpacity = strength * alpha;
    if (lit < 1) {
      stroke(path, PointsRedeemSuccessPalette.verdictChannel, 0.6 * alpha, 4.6);
      stroke(path, PointsRedeemSuccessPalette.verdictRed, 0.22 * alpha, 1.6);
    }
    if (lit == 0) return;
    final metric = path.computeMetrics().single;
    final end = metric.length * lit;
    final start = fromMiddle ? (metric.length - end) / 2 : 0.0;
    final head = start + end;
    final on = lit == 1 ? path : metric.extractPath(start, head);
    final glow = seamOpacity * (1 + 1.6 * flash + (lit < 1 ? 0.15 : 0));
    final core = Color.lerp(
      PointsRedeemSuccessPalette.verdictCore,
      PointsRedeemSuccessPalette.impactWhite,
      0.72 * flash,
    )!;
    stroke(on, PointsRedeemSuccessPalette.verdictRed, 0.05 * glow, 24);
    stroke(on, PointsRedeemSuccessPalette.verdictRed, 0.10 * glow, 13);
    if (lit == 1) {
      stroke(path, PointsRedeemSuccessPalette.verdictChannel, 0.6 * alpha, 4.6);
    }
    stroke(on, PointsRedeemSuccessPalette.verdictRed, 0.24 * glow, 6.5);
    stroke(on, PointsRedeemSuccessPalette.verdictRed, seamOpacity, 2.4);
    stroke(on, core, seamOpacity, 0.9 + flash);
    if (lit < 1) {
      final tips = [
        metric.extractPath(math.max(start, head - 5), head),
        if (fromMiddle) metric.extractPath(start, math.min(start + 5, head)),
      ];
      for (final tip in tips) {
        stroke(
          tip,
          PointsRedeemSuccessPalette.verdictRed,
          0.35 * seamOpacity,
          16,
        );
        stroke(tip, core, seamOpacity, 2.6);
      }
    }
  }

  void _line(Offset from, Offset to, Color color, double alpha, double width) =>
      canvas.drawLine(
        from,
        to,
        PointsRedeemSuccessPainter._stroke(
          color.withValues(alpha: alpha),
          width,
        ),
      );

  void _path(List<Offset> points, Color color, double alpha, double width) =>
      canvas.drawPath(
        Path()..addPolygon(points, false),
        PointsRedeemSuccessPainter._stroke(
          color.withValues(alpha: alpha),
          width,
        ),
      );

  void _fill(List<Offset> points, Color color, double alpha) => canvas.drawPath(
    PointsRedeemSuccessPainter._polygon(points),
    Paint()..color = color.withValues(alpha: alpha),
  );

  void _fade(
    Offset from,
    Offset to,
    Color color,
    double start, [
    double end = 0,
  ]) => canvas.drawLine(
    from,
    to,
    Paint()
      ..shader = ui.Gradient.linear(from, to, [
        color.withValues(alpha: start),
        color.withValues(alpha: end),
      ])
      ..strokeWidth = 1,
  );

  static double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;

  static double _smooth(double value) {
    final x = value.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }
}
