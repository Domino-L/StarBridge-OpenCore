import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../design_system/styles/chat_bubble_palette.dart';
import 'chat_bubble_skin.dart';

/// D392: the same skin seen on another person's (left) bubble. Every cut,
/// slash, slice, bracket and gradient is mirrored toward their avatar, and
/// the plate, border, glow and accents are one step weaker. A moving skin
/// moves for others too (user, 11-28), mirrored and at half strength, under
/// the same shared clock and limits; the entrance sweep is weaker too.
extension ChatBubbleSkinSides on ChatBubbleSkin {
  /// True for item skins (their own outline or accents); the standard bubble
  /// keeps its two existing sides.
  bool get hasSides =>
      paintAccent != null ||
      paintPlate != null ||
      shape != null ||
      cornerCut > 0;

  ChatBubbleSkin forOther() {
    if (!hasSides) return this;
    final cut = cornerCut;
    final ownShape =
        shape ?? (cut > 0 ? (RRect r) => chatBubbleOutline(r, cut) : null);
    final accent = paintAccent;
    final under = paintPlate;
    final sweep = motion;
    final plate = plateGradient;
    final glow = outlineGlow;
    return ChatBubbleSkin(
      ownFill: ownFill,
      ownBorder: ownBorder,
      otherFill: _scaled(otherFill, .62),
      otherBorder: _scaled(otherBorder, .5),
      timeColor: timeColor,
      radius: radius,
      tailRadius: tailRadius,
      continuedRadius: continuedRadius,
      motion: sweep == null
          ? null
          : ChatBubbleMotionDescription(
              sweepColor: _scaled(sweep.sweepColor, .6),
              entranceDuration: sweep.entranceDuration,
              hoverLift: sweep.hoverLift,
              layers: sweep.layers,
              quietOnJoin: sweep.quietOnJoin,
              flowColor: sweep.flowColor == null
                  ? null
                  : _scaled(sweep.flowColor!, .6),
              flowShape: sweep.flowShape == null
                  ? null
                  : _mirrored(sweep.flowShape!),
              flowPaint: switch (sweep.flowPaint) {
                final paint? => (canvas, outline, phase) => _halfMirrored(
                  canvas,
                  outline,
                  (c, o) => paint(c, o, phase),
                ),
                null => null,
              },
            ),
      paintAccent: accent == null
          ? null
          : (canvas, outline, t) =>
                _halfMirrored(canvas, outline, (c, o) => accent(c, o, t)),
      paintPlate: under == null
          ? null
          : _otherPlates[under] ??= (canvas, outline, t) =>
                _mirroredPaint(canvas, outline, (c, o) => under(c, o, t)),
      shape: ownShape == null ? null : _mirrored(ownShape),
      gradientEnd: gradientEnd,
      plateGradient: plate == null ? null : (fill) => _flipped(plate(fill)),
      outlineGlow: glow?.copyWith(color: _scaled(glow.color, .3)),
      padding: padding,
      legacyPadding: legacyPadding,
    );
  }
}

/// The mirrored plate per own plate, so its identity is stable (R1 P2-3).
final _otherPlates = Expando<ChatBubbleAccent>();

/// Paints [draw] mirrored toward the avatar, at full strength (the plate).
void _mirroredPaint(
  Canvas canvas,
  RRect outline,
  void Function(Canvas canvas, RRect outline) draw,
) {
  final rect = outline.outerRect;
  canvas
    ..save()
    ..translate(rect.left + rect.right, 0)
    ..scale(-1, 1);
  draw(canvas, outline);
  canvas.restore();
}

/// Paints [draw] mirrored toward the avatar at half strength.
void _halfMirrored(
  Canvas canvas,
  RRect outline,
  void Function(Canvas canvas, RRect outline) draw,
) {
  final rect = outline.outerRect;
  canvas.saveLayer(
    rect.inflate(12),
    Paint()..color = ChatBubblePalette.otherSideLayer,
  );
  canvas
    ..translate(rect.center.dx * 2, 0)
    ..scale(-1, 1);
  draw(canvas, _swapped(outline));
  canvas.restore();
}

Color _scaled(Color color, double alpha) =>
    color.withValues(alpha: color.a * alpha);

/// The same rounded rect with its left and right corners exchanged, so a
/// shape written for your own (right) bubble sees its usual corners.
RRect _swapped(RRect r) => RRect.fromLTRBAndCorners(
  r.left,
  r.top,
  r.right,
  r.bottom,
  topLeft: r.trRadius,
  topRight: r.tlRadius,
  bottomLeft: r.brRadius,
  bottomRight: r.blRadius,
);

ChatBubbleShape _mirrored(ChatBubbleShape shape) => (outline) {
  final matrix = Float64List(16)
    ..[0] = -1
    ..[5] = 1
    ..[10] = 1
    ..[15] = 1
    ..[12] = outline.outerRect.center.dx * 2;
  return shape(_swapped(outline)).transform(matrix);
};

Gradient _flipped(Gradient gradient) => switch (gradient) {
  LinearGradient(:final begin, :final end) => LinearGradient(
    begin: _flipX(begin),
    end: _flipX(end),
    colors: gradient.colors,
    stops: gradient.stops,
    tileMode: gradient.tileMode,
    transform: gradient.transform,
  ),
  RadialGradient(:final center, :final radius) => RadialGradient(
    center: _flipX(center),
    radius: radius,
    colors: gradient.colors,
    stops: gradient.stops,
    tileMode: gradient.tileMode,
    transform: gradient.transform,
  ),
  _ => gradient,
};

AlignmentGeometry _flipX(AlignmentGeometry value) => switch (value) {
  Alignment(:final x, :final y) => Alignment(-x, y),
  _ => value,
};
