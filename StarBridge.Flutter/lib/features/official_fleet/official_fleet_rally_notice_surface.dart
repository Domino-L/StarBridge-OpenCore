import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/styles/rally_notice_palette.dart';

/// Paints the opening and edge sweeps without relaying out the controls.
class OfficialFleetRallyNoticeSurface extends StatefulWidget {
  const OfficialFleetRallyNoticeSurface({
    required this.palette,
    required this.urgent,
    required this.child,
    super.key,
  });

  final RallyNoticePalette palette;
  final bool urgent;
  final Widget child;

  @override
  State<OfficialFleetRallyNoticeSurface> createState() =>
      _OfficialFleetRallyNoticeSurfaceState();
}

class _OfficialFleetRallyNoticeSurfaceState
    extends State<OfficialFleetRallyNoticeSurface>
    with TickerProviderStateMixin {
  static const _openingDuration = Duration(milliseconds: 520);
  late final _opening = AnimationController(
    vsync: this,
    duration: _openingDuration,
  )..addStatusListener(_openingStatusChanged);
  late final _sweep = AnimationController(vsync: this);
  late final _repaint = Listenable.merge([_opening, _sweep]);
  late final AppLifecycleListener _lifecycle;
  bool _active = false;
  bool _reduceMotion = false;
  bool _tickersEnabled = true;

  static int _periodMs(bool urgent) => urgent ? 2400 : 4200;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _active = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _active = state == AppLifecycleState.resumed;
        _syncMotion();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = resolveStarBridgeInteraction(context).reduceMotion;
    _tickersEnabled = TickerMode.valuesOf(context).enabled;
    _syncMotion();
  }

  @override
  void didUpdateWidget(OfficialFleetRallyNoticeSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.urgent != oldWidget.urgent) {
      final elapsed = _sweep.value * _periodMs(oldWidget.urgent);
      _sweep.value = math.min(elapsed / _periodMs(widget.urgent), 1.0);
      _syncMotion();
    }
  }

  void _openingStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) _syncMotion();
  }

  void _syncMotion() {
    if (_reduceMotion || !_active || !_tickersEnabled) {
      _opening.stop();
      _sweep.stop();
      if (_reduceMotion && !_opening.isCompleted) _opening.value = 1;
      return;
    }
    if (!_opening.isCompleted) {
      if (!_opening.isAnimating) _opening.forward();
    } else if (!_sweep.isAnimating) {
      _sweep.repeat(period: Duration(milliseconds: _periodMs(widget.urgent)));
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _opening.dispose();
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _RallyNoticePainter(
                surface: widget.palette.surface,
                line: widget.palette.line,
                lineWidth: widget.palette.lineWidth,
                glow: widget.palette.glow,
                glowOpacity: widget.palette.glowOpacity,
                opening: _opening,
                sweep: _sweep,
                motion: !_reduceMotion,
                periodMs: _periodMs(widget.urgent),
                lagMs: widget.urgent ? 300 : 500,
                repaint: _repaint,
              ),
            ),
          ),
        ),
      ),
      widget.child,
    ],
  );
}

Widget rallyBand({
  required Color surface,
  required Color line,
  required double lineWidth,
  required Widget child,
}) => CustomPaint(
  painter: _RallyNoticePainter(
    surface: surface,
    line: line,
    lineWidth: lineWidth,
  ),
  child: child,
);

class _RallyNoticePainter extends CustomPainter {
  _RallyNoticePainter({
    required this.surface,
    required this.line,
    required this.lineWidth,
    this.glow,
    this.glowOpacity = 0,
    this.opening = const AlwaysStoppedAnimation<double>(1),
    this.sweep = const AlwaysStoppedAnimation<double>(0),
    this.motion = false,
    this.periodMs = 0,
    this.lagMs = 0,
    super.repaint,
  });
  final Color surface, line;
  final Color? glow;
  final double lineWidth, glowOpacity;
  final Animation<double> opening, sweep;
  final bool motion;
  final int periodMs, lagMs;

  static const _openingCurve = Cubic(.2, .8, .2, 1);
  static const _sweepCurve = Cubic(.45, 0, .25, 1);
  static const _travelMs = 1400;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final fraction = motion ? _openingCurve.transform(opening.value) : 1.0;
    final opacity = motion ? (opening.value / .35).clamp(0.0, 1.0) : 1.0;
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(
      Rect.fromCenter(
        center: rect.center,
        width: size.width * fraction,
        height: size.height,
      ),
    );
    _drawFade(canvas, rect, surface, .18, opacity);

    final top = Rect.fromLTWH(0, 0, size.width, lineWidth);
    final bottom = top.shift(Offset(0, size.height - lineWidth));
    _drawFade(canvas, top, line, .28, opacity);
    _drawFade(canvas, bottom, line, .28, opacity);
    if (motion && opening.value == 1) {
      final elapsed = sweep.value * periodMs;
      _drawSweep(canvas, bottom, elapsed);
      _drawSweep(canvas, top, elapsed - lagMs);
    }
    canvas.restore();
  }

  void _drawFade(
    Canvas canvas,
    Rect rect,
    Color color,
    double stop,
    double opacity,
  ) {
    final clear = color.withValues(alpha: 0);
    final middle = color.withValues(alpha: color.a * opacity);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.centerLeft,
          rect.centerRight,
          [clear, middle, middle, clear],
          [0, stop, 1 - stop, 1],
        ),
    );
  }

  void _drawSweep(Canvas canvas, Rect edge, double elapsed) {
    if (elapsed <= 0 || elapsed >= _travelMs) return;
    final time = elapsed / _travelMs;
    final opacity = math.min(1.0, math.min(time / .18, (1 - time) / .18));
    final width = math.min(260.0, edge.width * .2);
    final rect = Rect.fromCenter(
      center: Offset(
        (edge.width + width) * _sweepCurve.transform(time) - width / 2,
        edge.center.dy,
      ),
      width: width,
      height: lineWidth + 1,
    );
    final glow = this.glow;
    if (glow == null) return;
    final clear = glow.withValues(alpha: 0);
    canvas.drawRect(
      rect,
      Paint()
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4)
        ..shader = ui.Gradient.linear(rect.centerLeft, rect.centerRight, [
          clear,
          glow.withValues(alpha: opacity * glowOpacity),
          clear,
        ]),
    );
    _drawFade(canvas, rect, glow, .5, opacity);
  }

  @override
  bool shouldRepaint(_RallyNoticePainter oldDelegate) =>
      surface != oldDelegate.surface ||
      line != oldDelegate.line ||
      lineWidth != oldDelegate.lineWidth ||
      glow != oldDelegate.glow ||
      glowOpacity != oldDelegate.glowOpacity ||
      motion != oldDelegate.motion ||
      periodMs != oldDelegate.periodMs ||
      lagMs != oldDelegate.lagMs;
}
