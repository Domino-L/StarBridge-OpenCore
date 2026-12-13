import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// The wordmark's lean (about 14°), shared by the title bar's slanted shapes
/// (待办 58, 定稿“顶栏丙斜切”).
const double starBridgeSlantDegrees = 14;

/// Horizontal run of a [starBridgeSlantDegrees] lean over [height].
double starBridgeSlantRun(double height) =>
    height * math.tan(starBridgeSlantDegrees * math.pi / 180);

/// A parallelogram leaning like the wordmark: the top edge is shifted right
/// of the bottom edge. With [leftOnly] only the left edge leans and the right
/// edge stays vertical (the account area's backing).
class SlantedBorder extends OutlinedBorder {
  const SlantedBorder({
    super.side,
    this.leftOnly = false,
    this.maxRun = double.infinity,
  });

  final bool leftOnly;

  /// Caps the horizontal run so a tight control (an avatar-only button) never
  /// cuts its content; the lean is gentler there, never deeper.
  final double maxRun;

  Path _path(Rect rect) {
    final run = math.min(
      math.min(starBridgeSlantRun(rect.height), rect.width / 3),
      maxRun,
    );
    return Path()
      ..moveTo(rect.left + run, rect.top)
      ..lineTo(rect.right, rect.top)
      ..lineTo(leftOnly ? rect.right : rect.right - run, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..close();
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.strokeInset);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect.deflate(side.strokeInset));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    // Same placement as RoundedRectangleBorder: the stroke's centre sits
    // strokeInset - width / 2 inside the outer edge (inside by default).
    canvas.drawPath(
      _path(rect.deflate(side.strokeInset - side.width / 2)),
      side.toPaint()..strokeJoin = ui.StrokeJoin.miter,
    );
  }

  @override
  ShapeBorder scale(double t) =>
      SlantedBorder(side: side.scale(t), leftOnly: leftOnly, maxRun: maxRun);

  @override
  SlantedBorder copyWith({BorderSide? side}) => SlantedBorder(
    side: side ?? this.side,
    leftOnly: leftOnly,
    maxRun: maxRun,
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is SlantedBorder
      ? SlantedBorder(
          side: BorderSide.lerp(a.side, side, t),
          leftOnly: leftOnly,
          maxRun: maxRun,
        )
      : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b is SlantedBorder
      ? SlantedBorder(
          side: BorderSide.lerp(side, b.side, t),
          leftOnly: b.leftOnly,
          maxRun: b.maxRun,
        )
      : super.lerpTo(b, t);

  @override
  bool operator ==(Object other) =>
      other is SlantedBorder &&
      other.side == side &&
      other.leftOnly == leftOnly &&
      other.maxRun == maxRun;

  @override
  int get hashCode => Object.hash(side, leftOnly, maxRun);
}
