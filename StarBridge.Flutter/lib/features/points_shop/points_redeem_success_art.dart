import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/styles/points_redeem_success_palette.dart';
import 'points_redeem_success_motion.dart';
import 'points_redeem_success_nightfall.dart';

class PointsRedeemSuccessArt extends StatefulWidget {
  const PointsRedeemSuccessArt({
    super.key,
    required this.image,
    required this.motion,
  });

  final ImageProvider image;
  final PointsRedeemSuccessMotion motion;

  @override
  State<PointsRedeemSuccessArt> createState() => _PointsRedeemSuccessArtState();
}

class _PointsRedeemSuccessArtState extends State<PointsRedeemSuccessArt> {
  ImageStream? _stream;
  ImageInfo? _image;
  late final _listener = ImageStreamListener(_onImage, onError: _onError);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(PointsRedeemSuccessArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _resolve();
    }
  }

  void _resolve() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (stream.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _image?.dispose();
    _image = null;
    _stream = stream;
    stream.addListener(_listener);
  }

  void _onImage(ImageInfo image, bool synchronous) {
    void replace() {
      _image?.dispose();
      _image = image;
    }

    if (synchronous) {
      replace();
    } else {
      setState(replace);
    }
  }

  void _onError(Object error, StackTrace? stackTrace) {
    if (_image != null) {
      setState(() {
        _image?.dispose();
        _image = null;
      });
    }
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = widget.motion;
    final image = _image?.image;
    // Reserve space only once a decoded hero can be painted.
    if (image == null) return const SizedBox.shrink();
    Widget art = RawImage(
      key: const ValueKey('redeem-success-promo'),
      image: image,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
    );
    if (motion.effect == PointsRedeemSuccessEffect.nightshade) {
      final sweep = motion.phase(1299, 1460, Curves.easeOutCubic);
      if (motion.nightArtFlash > 0) {
        final gain = 1 + 0.24 * motion.nightArtFlash;
        final lift = 18 * motion.nightArtFlash;
        art = ColorFiltered(
          colorFilter: ColorFilter.matrix([
            gain,
            0,
            0,
            0,
            lift,
            0,
            gain,
            0,
            0,
            lift,
            0,
            0,
            gain,
            0,
            lift,
            0,
            0,
            0,
            1,
            0,
          ]),
          child: art,
        );
      }
      if (sweep < 1) {
        final front = sweep * 1.12;
        art = ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => SweepGradient(
            transform: const GradientRotation(-math.pi / 2),
            colors: [
              Colors.white.withValues(alpha: 0.86 * (sweep * 8).clamp(0, 1)),
              Colors.white.withValues(alpha: 0.86 * (sweep * 8).clamp(0, 1)),
              Colors.transparent,
            ],
            stops: [0, (front - 0.12).clamp(0, 1), front.clamp(0, 1)],
          ).createShader(bounds),
          child: art,
        );
        if (sweep == 0) art = Opacity(opacity: 0, child: art);
      }
    } else if (motion.effect == PointsRedeemSuccessEffect.nightfall) {
      // the art opens from the middle outward with the oscilloscope line
      final open = motion.phase(1280, 1560, Curves.easeOutCubic);
      final slices = nightfallGlitchSlices(motion.ms);
      if (slices.isNotEmpty) {
        art = _NightfallSliced(slices: slices, child: art);
      }
      if (open < 1) {
        art = ClipRect(
          clipper: _NightfallOpenClip(open),
          child: open == 0 ? Opacity(opacity: 0, child: art) : art,
        );
      }
    } else {
      final reveal = motion.verdictArtReveal;
      if (reveal < 1) {
        art = CustomPaint(
          foregroundPainter: _VerdictRevealEdge(reveal, motion.impact),
          child: ClipRect(clipper: _VerdictRevealClip(reveal), child: art),
        );
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AspectRatio(aspectRatio: promoAspectRatio, child: art),
    );
  }
}

/// The art during a glitch step: each slice's band is covered with the plate
/// (60 %) and the art redrawn there shifted, with red and cyan edges, in the
/// bubble's r6 language (pixel sizes doubled for the card's scale).
class _NightfallSliced extends StatelessWidget {
  const _NightfallSliced({required this.slices, required this.child});

  static const _scale = 2.0;

  final List<(double, double, double)> slices;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      child,
      for (final (top, height, shift) in slices)
        Positioned.fill(
          child: ClipRect(
            clipper: _NightfallBand(top, height * _scale),
            child: ColoredBox(
              color: PointsRedeemSuccessPalette.nightfallBlack.withValues(
                alpha: 0.6,
              ),
              child: Transform.translate(
                offset: Offset(shift * _scale, 0),
                child: child,
              ),
            ),
          ),
        ),
      Positioned.fill(
        child: CustomPaint(painter: _NightfallBandEdges(slices, _scale)),
      ),
    ],
  );
}

class _NightfallBand extends CustomClipper<Rect> {
  const _NightfallBand(this.top, this.height);

  final double top;
  final double height;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, size.height * top, size.width, height);

  @override
  bool shouldReclip(_NightfallBand old) =>
      old.top != top || old.height != height;
}

class _NightfallBandEdges extends CustomPainter {
  const _NightfallBandEdges(this.slices, this.scale);

  final List<(double, double, double)> slices;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (top, height, shift) in slices) {
      final y = size.height * top;
      final h = height * scale;
      final dx = shift * scale;
      for (final (color, alpha, offset) in [
        (PointsRedeemSuccessPalette.nightfallSplitRed, 0.8, 1.5),
        (PointsRedeemSuccessPalette.nightfallCyan, 0.85, -1.5),
      ]) {
        final paint = Paint()
          ..color = color.withValues(alpha: alpha)
          ..strokeWidth = 0.9 * scale;
        final x = dx + offset * scale;
        canvas.drawLine(Offset(x, y), Offset(size.width + x, y), paint);
        canvas.drawLine(Offset(x, y + h), Offset(size.width + x, y + h), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_NightfallBandEdges old) => old.slices != slices;
}

class _NightfallOpenClip extends CustomClipper<Rect> {
  const _NightfallOpenClip(this.open);

  final double open;

  @override
  Rect getClip(Size size) => Rect.fromCenter(
    center: size.center(Offset.zero),
    width: size.width * open,
    height: size.height,
  );

  @override
  bool shouldReclip(_NightfallOpenClip oldClipper) => oldClipper.open != open;
}

/// Promo artwork (the shop hero renders) is 2400 × 920.
const promoAspectRatio = 2400 / 920;

Rect _verdictRevealRect(Size size, double reveal) => Rect.fromCenter(
  center: size.center(Offset.zero),
  width: size.width * reveal,
  height: size.height,
);

class _VerdictRevealClip extends CustomClipper<Rect> {
  const _VerdictRevealClip(this.reveal);

  final double reveal;

  @override
  Rect getClip(Size size) => _verdictRevealRect(size, reveal);

  @override
  bool shouldReclip(_VerdictRevealClip oldClipper) =>
      reveal != oldClipper.reveal;
}

class _VerdictRevealEdge extends CustomPainter {
  const _VerdictRevealEdge(this.reveal, this.impact);

  final double reveal;
  final double impact;

  @override
  void paint(Canvas canvas, Size size) {
    final opacity = math.max(impact, math.sin(math.pi * reveal));
    if (opacity <= 0) return;
    final rect = _verdictRevealRect(size, reveal);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final x in {rect.left, rect.right}) {
      for (final (color, alpha, width) in [
        (PointsRedeemSuccessPalette.verdictRed, 0.24, 7.0),
        (PointsRedeemSuccessPalette.verdictRed, 0.95, 2.4),
        (PointsRedeemSuccessPalette.verdictCore, 0.95, 0.9),
      ]) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x, rect.bottom),
          Paint()
            ..color = color.withValues(alpha: alpha * opacity)
            ..strokeWidth = width,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VerdictRevealEdge oldDelegate) =>
      reveal != oldDelegate.reveal || impact != oldDelegate.impact;
}
