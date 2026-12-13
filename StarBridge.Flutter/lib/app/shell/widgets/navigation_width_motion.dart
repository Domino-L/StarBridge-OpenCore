import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

/// Sidebar width motion (D608 motion pass, 12-05): opening and pinned
/// collapse take 220 ms on the suite curve; the hover sidebar retracts in
/// 160 ms on the exit curve. Reduced motion jumps. Nothing ticks at rest.
abstract final class NavigationWidthMotion {
  static const open = Duration(milliseconds: 220);
  static const retract = Duration(milliseconds: 160);

  /// Below this share of the open width the rows use the icon layout.
  static const labelThreshold = 0.6;

  static Duration timed(BuildContext context, Duration duration) {
    final data = InteractionScope.maybeOf(context);
    final reduced =
        (data != null && !data.animates) ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    return reduced ? Duration.zero : duration;
  }
}

/// Animates [width] and hands the builder the width of this frame. While
/// the width moves, [animating] is true.
class NavigationAnimatedWidth extends StatefulWidget {
  const NavigationAnimatedWidth({
    required this.width,
    required this.retracting,
    required this.builder,
    this.restWidth,
    super.key,
  });

  final double width;

  /// The sidebar may be folding back over the page (it is not floating).
  /// Only when the page's own room ([restWidth]) stays put does it use the
  /// exit timing: docking or collapsing moves the page with the sidebar, and
  /// both then share the 220 ms open timing.
  final bool retracting;
  final double? restWidth;
  final Widget Function(BuildContext context, double width, bool animating)
  builder;

  @override
  State<NavigationAnimatedWidth> createState() =>
      _NavigationAnimatedWidthState();
}

class _NavigationAnimatedWidthState extends State<NavigationAnimatedWidth>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);
  late double _from = widget.width;
  late double _to = widget.width;
  Curve _curve = SuiteMotion.curve;

  double get _value => _controller.isAnimating
      ? _from + (_to - _from) * _curve.transform(_controller.value)
      : _to;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduced motion switched on mid-motion: land at once.
    if (_controller.isAnimating &&
        NavigationWidthMotion.timed(context, NavigationWidthMotion.open) ==
            Duration.zero) {
      _controller.stop();
    }
  }

  @override
  void didUpdateWidget(NavigationAnimatedWidth oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.width == _to) return;
    final retracting =
        widget.retracting && oldWidget.restWidth == widget.restWidth;
    final duration = NavigationWidthMotion.timed(
      context,
      retracting ? NavigationWidthMotion.retract : NavigationWidthMotion.open,
    );
    _from = _value;
    _to = widget.width;
    _curve = retracting ? SuiteMotion.exitCurve : SuiteMotion.curve;
    if (duration == Duration.zero) {
      _controller.stop();
      return;
    }
    _controller
      ..duration = duration
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) =>
        widget.builder(context, _value, _controller.isAnimating),
  );
}

/// Lays the sidebar content out at a fixed [layoutWidth] and clips it to the
/// moving pane, so rows never squeeze or wrap mid-motion. Past [iconWidth]
/// the labels fade with [labelOpacity] instead of being cut off. The widget
/// tree is the same at rest and in motion, so rows keep their state; at rest
/// it neither clips nor masks.
class NavigationMotionClip extends StatelessWidget {
  const NavigationMotionClip({
    required this.layoutWidth,
    required this.iconWidth,
    required this.labelOpacity,
    required this.clip,
    required this.child,
    super.key,
  });

  final double layoutWidth;
  final double iconWidth;
  final double labelOpacity;
  final bool clip;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    clipBehavior: clip ? Clip.hardEdge : Clip.none,
    child: OverflowBox(
      alignment: AlignmentDirectional.topStart,
      minWidth: layoutWidth,
      maxWidth: layoutWidth,
      child: _LabelFade(
        iconWidth: iconWidth,
        opacity: labelOpacity,
        child: child,
      ),
    ),
  );
}

class _LabelFade extends SingleChildRenderObjectWidget {
  const _LabelFade({
    required this.iconWidth,
    required this.opacity,
    super.child,
  });

  final double iconWidth;
  final double opacity;

  @override
  _RenderLabelFade createRenderObject(BuildContext context) =>
      _RenderLabelFade(iconWidth, opacity);

  @override
  void updateRenderObject(BuildContext context, _RenderLabelFade render) {
    render
      ..iconWidth = iconWidth
      ..opacity = opacity;
  }
}

class _RenderLabelFade extends RenderProxyBox {
  _RenderLabelFade(this._iconWidth, this._opacity);

  double _iconWidth;
  double _opacity;

  set iconWidth(double value) {
    if (value == _iconWidth) return;
    _iconWidth = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  set opacity(double value) {
    if (value == _opacity) return;
    _opacity = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _fading;

  bool get _fading => _opacity < 1 && hasSize && size.width > _iconWidth;

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    if (!_fading) {
      layer = null;
      context.paintChild(child, offset);
      return;
    }
    final w = size.width;
    final soft = (_iconWidth - 12).clamp(0.0, _iconWidth) / w;
    final edge = _iconWidth / w;
    final faded = Colors.white.withValues(alpha: _opacity);
    final mask = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer();
    mask
      ..shader = LinearGradient(
        colors: [Colors.white, Colors.white, faded, faded],
        stops: [0, soft, edge, 1],
      ).createShader(Offset.zero & size)
      ..maskRect = offset & size
      ..blendMode = BlendMode.dstIn;
    layer = mask;
    context.pushLayer(mask, (context, offset) {
      context.paintChild(child, offset);
    }, offset);
  }
}

/// The workspace beside the sidebar; its left edge follows a pinned
/// collapse or expand on the same 220 ms curve as the sidebar.
class NavigationWorkspaceInset extends StatelessWidget {
  const NavigationWorkspaceInset({
    required this.left,
    required this.child,
    super.key,
  });

  final double left;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedPositioned(
    left: left,
    top: 0,
    right: 0,
    bottom: 0,
    duration: NavigationWidthMotion.timed(context, NavigationWidthMotion.open),
    curve: SuiteMotion.curve,
    child: child,
  );
}

/// When a row's label and icon take or drop the accent: on the moment the
/// shared indicator lands (after scan's fade, along rail/glow's slide), not
/// on the click frame. Keyboard, the standard suite and reduced motion stay
/// instant, as the indicator does.
abstract final class NavigationSelectionMotion {
  static (Duration, Curve) of(
    BuildContext context, {
    required bool selecting,
    required bool instant,
  }) {
    final data = InteractionScope.maybeOf(context);
    if (data == null ||
        instant ||
        !data.animates ||
        data.suite == InteractionSuite.standard) {
      return (Duration.zero, Curves.linear);
    }
    final m = data.motion;
    final scan = data.suite == InteractionSuite.scan;
    if (!selecting) return (scan ? m.fade : m.select, SuiteMotion.exitCurve);
    // Scan: the old mark fades (fade), then the new one locks; the colour
    // takes the same short beat right after. Rail stretches first, then
    // settles along navigate; glow slides along navigate.
    final lead = switch (data.suite) {
      InteractionSuite.scan => m.fade,
      InteractionSuite.rail => m.stretch,
      _ => Duration.zero,
    };
    final total = lead + (scan ? m.fade : m.navigate);
    if (total == Duration.zero) return (Duration.zero, Curves.linear);
    return (
      total,
      Interval(
        lead.inMicroseconds / total.inMicroseconds,
        1,
        curve: SuiteMotion.curve,
      ),
    );
  }
}

/// Eases a row between resting and selected colours with
/// [NavigationSelectionMotion]; the builder gets 0 (resting) … 1 (selected).
class NavigationSelectionTween extends StatelessWidget {
  const NavigationSelectionTween({
    required this.selected,
    required this.instant,
    required this.builder,
    super.key,
  });

  final bool selected;
  final bool instant;
  final Widget Function(BuildContext context, double t) builder;

  @override
  Widget build(BuildContext context) {
    final (duration, curve) = NavigationSelectionMotion.of(
      context,
      selecting: selected,
      instant: instant,
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selected ? 1 : 0),
      duration: duration,
      curve: curve,
      builder: (context, t, _) => builder(context, t),
    );
  }
}
