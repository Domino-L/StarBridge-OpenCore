import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/styles/organization_activity_palette.dart';
import 'organization_member_row.dart';

/// 0.7.4 TODO 42 (OrgPresenceMotion/说明.md, user 11-20 "可以"): the member
/// row's light when a member's public state really changes (online, offline,
/// away, in game, or the server/ship/location cells).
///
/// The board decides which rows changed and hands out one signal per changed
/// row; this file only draws. The real values are already on screen when the
/// light starts; the light sits above the row background and below its text,
/// takes no hits, adds no semantics and never moves or resizes the row.

/// One real change of a row: a fresh [serial] per change, and the new visible
/// state whose token colours the light.
@immutable
class OrganizationPresenceFlashSignal {
  const OrganizationPresenceFlashSignal(this.serial, this.presence);
  final int serial;
  final OrganizationMemberPresence presence;
}

/// Signals for the rows of one board, keyed by member reference.
class OrganizationPresenceFlashScope extends InheritedWidget {
  const OrganizationPresenceFlashScope({
    required this.signals,
    required super.child,
    super.key,
  });

  final Map<String, OrganizationPresenceFlashSignal> signals;

  static OrganizationPresenceFlashSignal? of(
    BuildContext context,
    String reference,
  ) => context
      .dependOnInheritedWidgetOfExactType<OrganizationPresenceFlashScope>()
      ?.signals[reference];

  @override
  bool updateShouldNotify(OrganizationPresenceFlashScope oldWidget) =>
      !identical(signals, oldWidget.signals);
}

/// The light layer of one row. Place it with [Positioned.fill] between the
/// row background and the row content.
class OrganizationPresenceFlash extends StatefulWidget {
  const OrganizationPresenceFlash({
    required this.signal,
    required this.color,
    required this.barStart,
    required this.barTop,
    required this.barBottom,
    super.key,
  });

  final OrganizationPresenceFlashSignal? signal;

  /// Colour of the new state (success, info, warning or offline token).
  final Color color;

  /// Geometry of the row's status bar, for rail's bar glow.
  final double barStart, barTop, barBottom;

  @override
  State<OrganizationPresenceFlash> createState() =>
      _OrganizationPresenceFlashState();
}

class _OrganizationPresenceFlashState extends State<OrganizationPresenceFlash>
    with TickerProviderStateMixin {
  /// One change: 0 to 1 over the suite's duration (1 = nothing drawn).
  late final _t = AnimationController(vsync: this, value: 1);

  /// The single held layer while a row keeps changing.
  late final _hold = AnimationController(vsync: this);
  late final _burst = BurstTracker(
    vsync: this,
    enterCount: 2,
    onChanged: _onBurst,
  );
  InteractionSuite _suite = InteractionSuite.standard;

  /// Whether any light is on (tests).
  @visibleForTesting
  bool get lit => _t.value < 1 || _hold.value > 0;

  @override
  void didUpdateWidget(OrganizationPresenceFlash old) {
    super.didUpdateWidget(old);
    final signal = widget.signal;
    if (signal == null) {
      // Page, filter or page leave: drop every light at once.
      if (old.signal != null) _settle();
      return;
    }
    if (signal.serial == old.signal?.serial) return;
    // No interaction scope (e.g. a bare surface) means no motion.
    final data = InteractionScope.maybeOf(context);
    if (data == null ||
        !data.animates ||
        data.suite == InteractionSuite.standard ||
        !TickerMode.valuesOf(context).enabled) {
      _settle();
      return;
    }
    _suite = data.suite;
    if (_burst.hit()) {
      // Same run: keep one layer, never sweep again.
      _t.value = 1;
      return;
    }
    _t
      ..duration = switch (_suite) {
        InteractionSuite.scan => const Duration(milliseconds: 460),
        _ => const Duration(milliseconds: 900),
      }
      ..forward(from: 0);
  }

  void _onBurst(bool active) {
    if (!mounted) return;
    if (active) {
      _hold
        ..duration = BurstMotion.enter
        ..forward();
    } else {
      _hold
        ..duration = BurstMotion.settle
        ..reverse();
    }
  }

  /// Latest values only: no layer, no running controller.
  void _settle() {
    _t.value = 1;
    _burst.reset();
    _hold.value = 0;
  }

  /// A hidden page (TickerMode off), reduced motion or another suite while a
  /// light plays ends it at once: when the page comes back only the latest
  /// values show and nothing resumes (R1 P1-3).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final data = InteractionScope.maybeOf(context);
    final ticking = TickerMode.valuesOf(context).enabled;
    if (data == null ||
        !data.animates ||
        !ticking ||
        data.suite == InteractionSuite.standard ||
        (data.suite != _suite && lit)) {
      _settle();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _hold.dispose();
    _burst.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: ClipRect(
        child: AnimatedBuilder(
          animation: Listenable.merge([_t, _hold]),
          builder: (context, _) => CustomPaint(
            key: const ValueKey('organization-presence-flash'),
            painter: _FlashPainter(
              suite: _suite,
              t: _t.value,
              hold: _hold.value,
              color: widget.color,
              barStart: widget.barStart,
              barTop: widget.barTop,
              barBottom: widget.barBottom,
              rtl: Directionality.of(context) == TextDirection.rtl,
            ),
          ),
        ),
      ),
    ),
  );
}

class _FlashPainter extends CustomPainter {
  _FlashPainter({
    required this.suite,
    required this.t,
    required this.hold,
    required this.color,
    required this.barStart,
    required this.barTop,
    required this.barBottom,
    required this.rtl,
  });

  final InteractionSuite suite;
  final double t, hold;
  final Color color;
  final double barStart, barTop, barBottom;
  final bool rtl;

  bool get idle => t >= 1 && hold <= 0;

  @override
  void paint(Canvas canvas, Size size) {
    if (idle || size.isEmpty) return;
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final rect = Offset.zero & size;
    if (hold > 0) {
      canvas.drawRect(
        rect,
        Paint()..color = color.withValues(alpha: 0.12 * hold),
      );
    }
    if (t >= 1) return;
    switch (suite) {
      case InteractionSuite.rail:
        _band(
          canvas,
          size,
          width: 0.45,
          from: -0.45,
          to: 1.27,
          progress: t,
          color: color,
          peak: 0.38,
        );
        final fade = 1 - t;
        final bar = Rect.fromLTWH(
          barStart,
          barTop,
          3,
          (size.height - barTop - barBottom).clamp(0, size.height),
        );
        canvas.drawRect(
          bar.inflate(1),
          Paint()
            ..color = color.withValues(alpha: 0.6 * fade)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
        canvas.drawRect(bar, Paint()..color = color.withValues(alpha: fade));
      case InteractionSuite.scan:
        final p = SuiteMotion.curve.transform(t);
        _band(
          canvas,
          size,
          width: 0.55,
          from: -0.60,
          to: 1.05,
          progress: p,
          color: OrganizationActivityPalette.presenceScanLight,
          peak: 0.30,
        );
        final y = size.height * p;
        final lineAlpha = 1 - 0.75 * p;
        final trail = Rect.fromLTRB(0, y - 10, size.width, y);
        canvas.drawRect(
          trail,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [
                color.withValues(alpha: 0.35 * lineAlpha),
                color.withValues(alpha: 0),
              ],
            ).createShader(trail),
        );
        canvas.drawRect(
          Rect.fromLTWH(0, y - 1, size.width, 2),
          Paint()..color = color.withValues(alpha: lineAlpha),
        );
      case InteractionSuite.glow:
        final fade = 1 - t;
        canvas.drawRect(
          rect,
          Paint()..color = color.withValues(alpha: 0.24 * fade),
        );
        canvas.drawRect(
          rect.deflate(0.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = color.withValues(alpha: 0.9 * fade),
        );
      case InteractionSuite.standard:
        break;
    }
  }

  /// A horizontal band [width] (share of the row) whose left edge travels
  /// from [from] to [to] (shares of the row width).
  void _band(
    Canvas canvas,
    Size size, {
    required double width,
    required double from,
    required double to,
    required double progress,
    required Color color,
    required double peak,
  }) {
    final left = size.width * (from + (to - from) * progress);
    final band = Rect.fromLTWH(left, 0, size.width * width, size.height);
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          colors: [
            color.withValues(alpha: 0),
            color.withValues(alpha: peak),
            color.withValues(alpha: 0),
          ],
        ).createShader(band),
    );
  }

  @override
  bool shouldRepaint(_FlashPainter old) =>
      old.t != t ||
      old.hold != hold ||
      old.suite != suite ||
      old.color != color ||
      old.rtl != rtl;
}

/// Rail only: a cell's text rolls vertically to its new value (240 ms) when
/// its row's signal changes. Other suites and reduced motion swap in place.
class OrganizationRollingCell extends StatefulWidget {
  const OrganizationRollingCell({
    required this.signal,
    required this.child,
    super.key,
  });

  final OrganizationPresenceFlashSignal? signal;
  final Widget child;

  @override
  State<OrganizationRollingCell> createState() =>
      _OrganizationRollingCellState();
}

class _OrganizationRollingCellState extends State<OrganizationRollingCell>
    with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 240),
  );
  Widget? _previous;

  @override
  void didUpdateWidget(OrganizationRollingCell old) {
    super.didUpdateWidget(old);
    final signal = widget.signal;
    if (signal == null) {
      _t.value = 1;
      _previous = null;
      return;
    }
    if (signal.serial == old.signal?.serial) return;
    final data = InteractionScope.maybeOf(context);
    if (data == null ||
        !data.animates ||
        data.suite != InteractionSuite.rail ||
        !TickerMode.valuesOf(context).enabled) {
      _t.value = 1;
      _previous = null;
      return;
    }
    _previous = old.child;
    _t.forward(from: 0);
  }

  /// Hidden page, reduced motion or another suite mid-roll: show only the
  /// latest value (R1 P1-3).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final data = InteractionScope.maybeOf(context);
    if (data == null ||
        !data.animates ||
        data.suite != InteractionSuite.rail ||
        !TickerMode.valuesOf(context).enabled) {
      _t.value = 1;
      _previous = null;
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _t,
    child: widget.child,
    builder: (context, child) {
      final previous = _previous;
      if (_t.value >= 1 || previous == null) return child!;
      final c = SuiteMotion.curve.transform(_t.value);
      Widget layer(Widget content, double dy, double opacity) => Align(
        alignment: AlignmentDirectional.topStart,
        child: FractionalTranslation(
          translation: Offset(0, dy),
          child: Opacity(opacity: opacity, child: content),
        ),
      );
      return Stack(
        children: [
          // Screen readers get the latest value, in place, on every frame:
          // never moved and never clipped, so it is never dropped from the
          // semantics tree (R1 P1-4, R2 P1-1). It also sizes the cell, as
          // the latest value does without motion.
          Opacity(opacity: 0, alwaysIncludeSemantics: true, child: child!),
          // What the eye sees: both values roll inside the cell, with no
          // semantics of their own.
          Positioned.fill(
            child: ExcludeSemantics(
              child: ClipRect(
                child: Stack(
                  children: [
                    Positioned.fill(child: layer(child, 1 - c, c)),
                    Positioned.fill(child: layer(previous, -c, 1 - c)),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
