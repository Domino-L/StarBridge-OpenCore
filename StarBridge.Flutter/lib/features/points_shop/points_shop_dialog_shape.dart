import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

/// Dialog outline for the exchange shop (D220): the client's angular look
/// instead of a large rounded panel — top-left and bottom-right corners cut
/// at 45°, a hairline edge, and a short accent line along the top.
class PointsDialogBorder extends OutlinedBorder {
  const PointsDialogBorder({this.cut = 16, this.accent, super.side});

  final double cut;

  /// Color of the short accent line at the top-left; null draws none.
  final Color? accent;

  Path _path(Rect r) {
    final c = math.min(cut, math.min(r.width, r.height) / 4);
    return Path()
      ..moveTo(r.left + c, r.top)
      ..lineTo(r.right, r.top)
      ..lineTo(r.right, r.bottom - c)
      ..lineTo(r.right - c, r.bottom)
      ..lineTo(r.left, r.bottom)
      ..lineTo(r.left, r.top + c)
      ..close();
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect.deflate(side.width));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style != BorderStyle.none && side.width > 0) {
      canvas.drawPath(_path(rect), side.toPaint());
    }
    final line = accent;
    if (line != null) {
      final c = math.min(cut, math.min(rect.width, rect.height) / 4);
      canvas.drawLine(
        Offset(rect.left + c, rect.top + 1),
        Offset(rect.left + c + math.min(120, rect.width / 3), rect.top + 1),
        Paint()
          ..color = line
          ..strokeWidth = 2,
      );
    }
  }

  @override
  PointsDialogBorder copyWith({BorderSide? side}) =>
      PointsDialogBorder(cut: cut, accent: accent, side: side ?? this.side);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  ShapeBorder scale(double t) =>
      PointsDialogBorder(cut: cut * t, accent: accent, side: side.scale(t));
}

/// The shop's dialog shape with the current theme's hairline and accent.
PointsDialogBorder pointsDialogShape(BuildContext context, {Color? accent}) {
  final tokens = context.tokens;
  return PointsDialogBorder(
    accent: accent ?? tokens.colors.accent,
    side: BorderSide(
      color: tokens.colors.textPrimary.withValues(alpha: 0.16),
      width: tokens.stroke.hairline,
    ),
  );
}
