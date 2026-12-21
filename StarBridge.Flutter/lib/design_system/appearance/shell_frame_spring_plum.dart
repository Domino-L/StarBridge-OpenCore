import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../styles/holiday_spring_palette.dart';

/// 一团向外淡掉的圆光。
void springGlow(Canvas canvas, Offset c, double radius, Color color, double a) {
  canvas.drawCircle(
    c,
    radius,
    Paint()
      ..shader = ui.Gradient.radial(c, radius, [
        color.withValues(alpha: a),
        color.withValues(alpha: 0),
      ]),
  );
}

/// 春节外框的梅：花瓣、整朵花、花苞和枝。只管画形状，模糊和浓淡由画笔套。
class SpringPlum {
  const SpringPlum(this.dark);

  final bool dark;

  /// 一片花瓣：从花心沿 [a] 张开，瓣尖圆、微微内凹。
  Path petal(Offset c, double a, double r, double width) {
    Offset at(double along, double side) =>
        c +
        Offset(math.cos(a), math.sin(a)) * (r * along) +
        Offset(-math.sin(a), math.cos(a)) * (r * side * width);
    final p = [
      at(.14, -.14),
      at(.46, -.72),
      at(1.08, -.54),
      at(.98, 0),
      at(1.08, .54),
      at(.46, .72),
      at(.14, .14),
    ];
    return Path()
      ..moveTo(c.dx, c.dy)
      ..lineTo(p[0].dx, p[0].dy)
      ..cubicTo(p[1].dx, p[1].dy, p[2].dx, p[2].dy, p[3].dx, p[3].dy)
      ..cubicTo(p[4].dx, p[4].dy, p[5].dx, p[5].dy, p[6].dx, p[6].dy)
      ..close();
  }

  /// 梅花：五片瓣、花心和花蕊。
  void blossom(Canvas canvas, math.Random rng, double x, double y, double r) {
    final c = Offset(x, y);
    final turn = rng.nextDouble() * 6;
    final heart = dark
        ? HolidaySpringArt.petalHeartDark
        : HolidaySpringArt.petalHeartLight;
    final edge = dark
        ? HolidaySpringArt.petalEdgeDark
        : HolidaySpringArt.petalEdgeLight;
    final fill = Paint()
      ..shader = ui.Gradient.radial(
        c,
        r * 1.06,
        [heart, Color.lerp(heart, edge, .72)!, edge],
        const [.12, .62, 1],
      );
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(.35, r * .05)
      ..color = HolidaySpringArt.petalRim.withValues(alpha: .55);
    final vein = Paint()
      ..strokeWidth = math.max(.3, r * .035)
      ..color = HolidaySpringArt.petalRim.withValues(alpha: .26);
    for (var i = 0; i < 5; i++) {
      final a = turn + i * math.pi * 2 / 5;
      final leaf = petal(c, a, r, .92);
      canvas.drawPath(leaf, fill);
      // 相邻花瓣一深一浅、瓣尖提亮，五片才分得开。
      canvas.drawPath(
        leaf,
        Paint()
          ..shader = ui.Gradient.linear(
            c,
            c + Offset(math.cos(a), math.sin(a)) * r,
            [
              HolidaySpringArt.calyx.withValues(alpha: i.isEven ? .34 : .12),
              HolidaySpringArt.calyx.withValues(alpha: 0),
              HolidaySpringArt.petalRim.withValues(alpha: .3),
            ],
            const [0, .55, 1],
          ),
      );
      canvas.drawPath(leaf, rim);
      canvas.drawLine(
        c + Offset(math.cos(a), math.sin(a)) * (r * .3),
        c + Offset(math.cos(a), math.sin(a)) * (r * .72),
        vein,
      );
    }
    springGlow(canvas, c, r * .42, HolidaySpringArt.bud, .55);
    final filament = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(.4, r * .045)
      ..color = HolidaySpringArt.goldShine.withValues(alpha: .9);
    final anther = Paint()..color = HolidaySpringArt.sparkPale;
    for (var i = 0; i < 7; i++) {
      final a = turn + i * math.pi * 2 / 7;
      final reach = r * (.34 + rng.nextDouble() * .2);
      final tip = c + Offset(math.cos(a), math.sin(a)) * reach;
      final bend =
          c + Offset(math.cos(a + .35), math.sin(a + .35)) * reach * .6;
      canvas.drawPath(
        Path()
          ..moveTo(c.dx, c.dy)
          ..quadraticBezierTo(bend.dx, bend.dy, tip.dx, tip.dy),
        filament,
      );
      canvas.drawCircle(tip, r * .07, anther);
    }
    canvas.drawCircle(c, r * .09, Paint()..color = HolidaySpringArt.goldShine);
  }

  /// 花苞：鼓起的花骨朵，底下两片深色花托。
  void bud(Canvas canvas, double x, double y) {
    final c = Offset(x, y);
    final calyx = Paint()..color = HolidaySpringArt.calyx;
    canvas.drawCircle(c.translate(-1.2, 1.7), 1.3, calyx);
    canvas.drawCircle(c.translate(1.2, 1.7), 1.3, calyx);
    canvas.drawCircle(
      c,
      2.5,
      Paint()
        ..shader = ui.Gradient.radial(c.translate(-.8, -.9), 3.2, const [
          HolidaySpringArt.petalHeartDark,
          HolidaySpringArt.bud,
        ]),
    );
  }

  /// 一根枝：沿折线取点，两侧按粗细外扩成一整条，越往梢越细；
  /// 上沿一道亮边、下沿一道暗边，几处节疤。
  void limb(
    Canvas canvas,
    math.Random rng,
    List<Offset> p,
    double w0,
    double w1,
  ) {
    final bark = dark ? HolidaySpringArt.barkDark : HolidaySpringArt.barkLight;
    final spine = <Offset>[p.first];
    final width = <double>[w0];
    for (var i = 0; i < p.length - 1; i++) {
      final a = p[i], b = p[i + 1];
      const steps = 6;
      final normal = Offset(-(b - a).dy, (b - a).dx) / (b - a).distance;
      final kink = (rng.nextDouble() - .5) * (b - a).distance * .2;
      for (var j = 1; j <= steps; j++) {
        final t = j / steps;
        spine.add(
          Offset.lerp(a, b, t)! + normal * (math.sin(t * math.pi) * kink),
        );
        width.add(w0 + (w1 - w0) * (i + t) / (p.length - 1));
      }
    }
    Offset side(int i, double k) {
      final d =
          spine[math.min(i + 1, spine.length - 1)] - spine[math.max(i - 1, 0)];
      var n = Offset(-d.dy, d.dx) / d.distance;
      if (n.dy > 0) n = -n;
      return spine[i] + n * (width[i] / 2 * k);
    }

    Path line(double k) {
      final path = Path()..moveTo(side(0, k).dx, side(0, k).dy);
      for (var i = 1; i < spine.length; i++) {
        path.lineTo(side(i, k).dx, side(i, k).dy);
      }
      return path;
    }

    final shape = line(1);
    for (var i = spine.length - 1; i >= 0; i--) {
      shape.lineTo(side(i, -1).dx, side(i, -1).dy);
    }
    canvas.drawPath(shape..close(), Paint()..color = bark);
    canvas.drawCircle(spine.first, w0 / 2, Paint()..color = bark);
    canvas.drawCircle(spine.last, w1 / 2, Paint()..color = bark);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = math.max(.5, w0 * .24);
    canvas.drawPath(line(-.55), edge..color = HolidaySpringArt.barkShade);
    canvas.drawPath(line(.55), edge..color = HolidaySpringArt.barkLit);
    for (var i = 4; i < spine.length - 2; i += 7) {
      canvas.drawCircle(
        side(i, .8),
        width[i] * .28,
        Paint()..color = HolidaySpringArt.barkShade,
      );
    }
  }
}
