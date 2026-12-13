import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/styles/points_redeem_success_palette.dart';
import 'points_redeem_success_motion.dart';

void paintRedeemSuccessTexture(
  Canvas canvas,
  Rect bounds,
  Path outline,
  PointsRedeemSuccessMotion motion,
) {
  final visibility = motion.phase(1460, PointsRedeemSuccessMotion.settleMs);
  if (visibility == 0) return;
  canvas.save();
  canvas.clipPath(outline);
  if (motion.effect == PointsRedeemSuccessEffect.nightfall) {
    // 夜幕之声: faint scan lines, like the members plate
    final scan = Paint()
      ..color = PointsRedeemSuccessPalette.nightfallCyan.withValues(
        alpha: visibility * 0.05,
      )
      ..strokeWidth = 0.8;
    for (var y = bounds.top + 3; y < bounds.bottom; y += 5) {
      canvas.drawLine(Offset(bounds.left, y), Offset(bounds.right, y), scan);
    }
    canvas.restore();
    return;
  }
  final night = motion.effect == PointsRedeemSuccessEffect.nightshade;
  final paint = Paint()
    ..color =
        (night
                ? PointsRedeemSuccessPalette.nightGray
                : PointsRedeemSuccessPalette.verdictCool)
            .withValues(alpha: visibility * (night ? 0.115 : 0.065))
    ..strokeWidth = 0.8;
  final center = bounds.center.dx;
  if (night) {
    final horizon = Offset(center, bounds.top + bounds.height * 0.34);
    final floor = bounds.bottom;
    for (var i = -8; i <= 8; i++) {
      final x = center + i * bounds.width / 12;
      canvas.drawLine(
        Offset(horizon.dx + (x - center) * 0.11, horizon.dy),
        Offset(x, floor),
        paint,
      );
    }
    for (var i = 1; i <= 10; i++) {
      final depth = math.pow(i / 10, 2).toDouble();
      final y = horizon.dy + (floor - horizon.dy) * depth;
      final half = bounds.width * (0.07 + 0.61 * depth);
      canvas.drawLine(
        Offset(center - half, y),
        Offset(center + half, y),
        paint,
      );
      for (var x = center - half; x < center + half; x += 12) {
        canvas.drawLine(Offset(x, y), Offset(x, y - 3), paint);
      }
    }
  } else {
    for (final direction in [-1, 1]) {
      canvas.save();
      canvas.translate(center, bounds.top);
      canvas.scale(direction.toDouble(), 1);
      final half = bounds.width / 2;
      for (var y = 28.0; y < bounds.height; y += 28) {
        final fold = Path()
          ..moveTo(half * 0.08, y + 22)
          ..lineTo(half * 0.42, y + 22)
          ..lineTo(half * 0.58, y)
          ..lineTo(half, y);
        canvas.drawPath(fold, paint..style = PaintingStyle.stroke);
        for (var x = half * 0.61; x < half; x += 12) {
          canvas.drawLine(Offset(x, y + 4), Offset(x - 5, y + 10), paint);
        }
      }
      canvas.restore();
    }
  }
  canvas.restore();
}
