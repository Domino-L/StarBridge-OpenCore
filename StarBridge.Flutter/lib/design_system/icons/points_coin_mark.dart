import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Citizen points mark: a ring with a small four-point star inside, so it
/// never reads as the brand's bare star in the window corner.
class PointsCoinMark extends StatelessWidget {
  const PointsCoinMark({
    required this.size,
    required this.color,
    this.glow = 0,
    super.key,
  });

  final double size;
  final Color color;
  final double glow;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _CoinPainter(color, glow));
}

class _CoinPainter extends CustomPainter {
  _CoinPainter(this.color, this.glow);

  final Color color;
  final double glow;

  @override
  void paint(Canvas canvas, Size size) =>
      paintPointsCoinMark(canvas, size, color, glow: glow);

  @override
  bool shouldRepaint(_CoinPainter old) =>
      old.color != color || old.glow != glow;
}

/// Paints the same citizen-points mark for semantic icons and standalone use.
void paintPointsCoinMark(
  Canvas canvas,
  Size size,
  Color color, {
  double glow = 0,
}) {
  final c = size.center(Offset.zero);
  final ring = size.shortestSide * 0.44;
  canvas.drawCircle(
    c,
    ring,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.4, size.shortestSide * 0.09)
      ..color = color,
  );
  final r = ring * 0.58;
  final w = r * 0.26 * 0.35;
  final star = Path()
    ..moveTo(c.dx, c.dy - r)
    ..quadraticBezierTo(c.dx + w, c.dy - w, c.dx + r, c.dy)
    ..quadraticBezierTo(c.dx + w, c.dy + w, c.dx, c.dy + r)
    ..quadraticBezierTo(c.dx - w, c.dy + w, c.dx - r, c.dy)
    ..quadraticBezierTo(c.dx - w, c.dy - w, c.dx, c.dy - r)
    ..close();
  if (glow > 0) {
    canvas.drawPath(
      star,
      Paint()
        ..color = color.withValues(alpha: 0.55 * glow)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 + 3 * glow),
    );
  }
  canvas.drawPath(star, Paint()..color = color);
}
