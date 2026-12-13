import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

/// 0.7.4 (D200): the card's art is never drawn larger than twice its pixels.
const shipInfoArtMaxScale = 2.0;

/// The box the art may fill inside [box], or null when covering [box] needs
/// no more than [maxScale] (the art then fills the whole frame as before).
Size? shipInfoArtCappedSize(
  Size? pixels,
  Size box, {
  double maxScale = shipInfoArtMaxScale,
}) {
  if (pixels == null || pixels.isEmpty || !box.isFinite || box.isEmpty) {
    return null;
  }
  final cover = math.max(box.width / pixels.width, box.height / pixels.height);
  if (cover <= maxScale) return null;
  return Size(
    math.min(box.width, pixels.width * maxScale),
    math.min(box.height, pixels.height * maxScale),
  );
}

/// Draws [child] (the hero art) at most [shipInfoArtMaxScale] times the pixels
/// of the image it shows. Past that the art keeps that size, its edges fade,
/// and a dark gradient fills the rest of the frame.
///
/// The pixels are read from the image [child] actually paints, whatever drew
/// it (a bundled asset, an SCM remote image, a shared photo), so no caller has
/// to know its source. Before an image is decoded the art fills the frame as
/// before. A newly decoded image is held back for the one frame in which its
/// size is decided, so it never shows at the wrong scale first. The widget
/// tree keeps one shape either way, so [child] keeps its state.
class ShipInfoArtCap extends StatefulWidget {
  const ShipInfoArtCap({
    required this.alignment,
    required this.child,
    super.key,
  });

  final AlignmentGeometry alignment;
  final Widget child;

  @override
  State<ShipInfoArtCap> createState() => _ShipInfoArtCapState();
}

class _ShipInfoArtCapState extends State<ShipInfoArtCap> {
  Size? _pixels;

  void _seen(Size pixels) {
    if (mounted && pixels != _pixels) setState(() => _pixels = pixels);
  }

  /// Soft edges along [axis] while capped, so the art melts into the fill.
  static Widget _fade(Axis axis, bool capped, Widget child) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (bounds) => LinearGradient(
      begin: axis == Axis.horizontal
          ? Alignment.centerLeft
          : Alignment.topCenter,
      end: axis == Axis.horizontal
          ? Alignment.centerRight
          : Alignment.bottomCenter,
      colors: [
        Colors.white.withValues(alpha: capped ? 0 : 1),
        Colors.white,
        Colors.white,
        Colors.white.withValues(alpha: capped ? 0 : 1),
      ],
      stops: const [0, .14, .86, 1],
    ).createShader(bounds),
    child: child,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = shipInfoArtCappedSize(_pixels, box.biggest);
      final capped = size != null;
      final tokens = context.tokens;
      final deep = tokens.colors.scrim.withValues(alpha: 1);
      return Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            key: const Key('ship-info-art-fill'),
            decoration: capped
                ? BoxDecoration(
                    gradient: RadialGradient(
                      center: widget.alignment.resolve(
                        Directionality.of(context),
                      ),
                      radius: 1.1,
                      colors: [tokens.surfaces.raised.fill, deep],
                    ),
                  )
                : const BoxDecoration(),
          ),
          Align(
            alignment: widget.alignment,
            child: SizedBox.fromSize(
              key: const Key('ship-info-art-frame'),
              size: size ?? box.biggest,
              child: _fade(
                Axis.vertical,
                capped,
                _fade(
                  Axis.horizontal,
                  capped,
                  _ArtProbe(
                    known: _pixels,
                    onPixels: _seen,
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Finds the pixels of the image its child paints, and reports a new size
/// before painting it.
class _ArtProbe extends SingleChildRenderObjectWidget {
  const _ArtProbe({
    required this.known,
    required this.onPixels,
    required super.child,
  });

  final Size? known;
  final ValueChanged<Size> onPixels;

  @override
  _RenderArtProbe createRenderObject(BuildContext context) =>
      _RenderArtProbe(known, onPixels);

  @override
  void updateRenderObject(BuildContext context, _RenderArtProbe renderObject) {
    renderObject
      ..known = known
      ..onPixels = onPixels;
  }
}

class _RenderArtProbe extends RenderProxyBox {
  _RenderArtProbe(this._known, this.onPixels);

  Size? _known;
  set known(Size? value) {
    if (value == _known) return;
    _known = value;
    markNeedsPaint();
  }

  ValueChanged<Size> onPixels;
  Size? _reporting;

  @override
  void paint(PaintingContext context, Offset offset) {
    final pixels = shipInfoPaintedImagePixels(child);
    if (pixels != null && pixels != _known) {
      // Decide the size first; paint the art from the next frame on.
      if (_reporting != pixels) {
        _reporting = pixels;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _reporting = null;
          if (attached) onPixels(pixels);
        });
        SchedulerBinding.instance.ensureVisualUpdate();
      }
      return;
    }
    super.paint(context, offset);
  }
}

/// The pixel size of the first decoded image under [node] that is painted;
/// an [IndexedStack] counts only its shown child.
Size? shipInfoPaintedImagePixels(RenderObject? node) {
  if (node == null) return null;
  if (node is RenderImage) {
    final image = node.image;
    return image == null
        ? null
        : Size(image.width.toDouble(), image.height.toDouble());
  }
  Size? found;
  if (node is RenderIndexedStack) {
    var index = 0;
    node.visitChildren((child) {
      if (found == null && index++ == node.index) {
        found = shipInfoPaintedImagePixels(child);
      }
    });
    return found;
  }
  node.visitChildren((child) {
    found ??= shipInfoPaintedImagePixels(child);
  });
  return found;
}
