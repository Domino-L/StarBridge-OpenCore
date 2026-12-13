import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/styles/achievement_hall_palette.dart';

class AchievementHallScenePainter extends CustomPainter {
  const AchievementHallScenePainter(
    this.palette, {
    required this.journey,
    this.framed = true,
  });

  final AchievementHallPalette palette;
  final bool journey;

  /// False for the page-wide backdrop behind every achievements view (12-02).
  final bool framed;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final paint = Paint();
    if (journey) {
      _paintStarChart(canvas, size, paint);
    } else {
      canvas.drawRect(bounds, paint..color = palette.wall);
      canvas.drawRect(
        bounds,
        paint
          ..shader = RadialGradient(
            center: Alignment.topCenter,
            radius: .58,
            colors: [
              palette.lamp.withValues(alpha: .22),
              palette.lamp.withValues(alpha: 0),
            ],
          ).createShader(bounds),
      );
      paint
        ..shader = null
        ..strokeWidth = 1
        ..color = palette.lamp.withValues(alpha: .63);
      canvas.drawLine(
        Offset(size.width * .22, 1),
        Offset(size.width * .78, 1),
        paint,
      );
    }
    if (!framed) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(bounds.deflate(.5), const Radius.circular(12)),
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = (journey ? palette.chart : palette.lamp).withValues(
          alpha: .38,
        ),
    );
  }

  void _paintStarChart(Canvas canvas, Size size, Paint paint) {
    final bounds = Offset.zero & size;
    canvas.drawRect(
      bounds,
      paint
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.sky, palette.horizon, palette.sky],
        ).createShader(bounds),
    );

    paint.shader = null;
    final random = math.Random(241);
    for (var i = 0; i < size.width * size.height / 3400; i++) {
      final point = Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      );
      final radius = .3 + .65 * random.nextDouble();
      paint.color = palette.stars.withValues(
        alpha: .12 + .19 * random.nextDouble(),
      );
      canvas.drawCircle(point, radius, paint);
    }

    Offset locate(double x, double y) =>
        Offset(size.width * x, size.height * y);
    paint
      ..color = palette.chart.withValues(alpha: .25)
      ..strokeWidth = .65
      ..style = PaintingStyle.stroke;
    for (final constellation in const [
      [(.06, .25), (.14, .14), (.22, .21), (.27, .14)],
      [(.72, .19), (.79, .12), (.87, .17), (.93, .10)],
      [(.36, .67), (.42, .77), (.53, .70), (.60, .82)],
    ]) {
      final path = Path()
        ..addPolygon([for (final (x, y) in constellation) locate(x, y)], false);
      canvas.drawPath(path, paint);
    }
    paint.style = PaintingStyle.fill;
    for (final (x, y, radius) in const [
      (.06, .25, 2.8),
      (.14, .14, 4.0),
      (.22, .21, 2.4),
      (.27, .14, 2.6),
      (.42, .77, 3.5),
      (.53, .70, 2.8),
      (.60, .82, 3.1),
      (.72, .19, 2.4),
      (.87, .17, 4.2),
      (.93, .10, 2.7),
    ]) {
      final point = locate(x, y);
      paint.color = palette.stars.withValues(alpha: .25);
      canvas.drawLine(
        point - Offset(radius, 0),
        point + Offset(radius, 0),
        paint,
      );
      canvas.drawLine(
        point - Offset(0, radius),
        point + Offset(0, radius),
        paint,
      );
      paint.color = palette.stars.withValues(alpha: .72);
      canvas.drawCircle(point, radius * .26, paint);
    }

    for (final (x, y, angle, spread, color, opacity) in [
      (.49, .50, -.39, .15, palette.nebula, .26),
      (.72, .59, -.57, .08, palette.nebulaAccent, .17),
    ]) {
      canvas.save();
      canvas.translate(size.width * x, size.height * y);
      canvas.rotate(angle);
      canvas.scale(size.longestSide * .69, size.shortestSide * spread);
      const band = Rect.fromLTWH(-1, -1, 2, 2);
      canvas.drawOval(
        band,
        paint
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: opacity),
              color.withValues(alpha: opacity * .42),
              color.withValues(alpha: 0),
            ],
            stops: const [0, .42, 1],
          ).createShader(band),
      );
      canvas.restore();
    }

    final chartInk = palette.chart.withValues(alpha: .44);
    paint
      ..shader = null
      ..color = chartInk
      ..strokeWidth = .65;
    for (var x = 14.0; x < size.width - 8; x += 24) {
      canvas.drawLine(
        Offset(x, size.height - 1),
        Offset(x, size.height - 5),
        paint,
      );
    }
    for (var y = 14.0; y < size.height - 8; y += 24) {
      canvas.drawLine(Offset(1, y), Offset(5, y), paint);
    }
  }

  @override
  bool shouldRepaint(AchievementHallScenePainter oldDelegate) =>
      oldDelegate.palette.light != palette.light ||
      oldDelegate.journey != journey;
}
