import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// Set once Home has been scrolled down. The hint then rests for the rest of
/// this run, also after Home is rebuilt (D610).
final homeScrolledThisRun = ValueNotifier(false);

class HomeScrollHint extends StatefulWidget {
  const HomeScrollHint({
    required this.still,
    required this.onPressed,
    super.key,
  });

  final bool still;
  final VoidCallback onPressed;

  @override
  State<HomeScrollHint> createState() => _HomeScrollHintState();
}

class _HomeScrollHintState extends State<HomeScrollHint> {
  // A ticker draws at the display's full rate (about 74 frames a second on an
  // idle home page at 240 Hz, 12-04). The pulse steps at 30 a second instead.
  static const _length = Duration(milliseconds: 1050);
  static const _step = Duration(milliseconds: 34);
  final _pulse = ValueNotifier<double>(1);
  Timer? _next;
  Timer? _playing;

  @override
  void initState() {
    super.initState();
    _schedule(const Duration(seconds: 2));
  }

  void _schedule(Duration delay) {
    if (widget.still) return;
    _next = Timer(delay, () {
      if (!_underRootPopup()) _play();
      _schedule(const Duration(milliseconds: 3400));
    });
  }

  // A dialog on the root navigator covers Home without changing anything the
  // page can see from inside the shell's own navigator.
  bool _underRootPopup() {
    Route<Object?>? top;
    Navigator.maybeOf(context, rootNavigator: true)?.popUntil((route) {
      top = route;
      return true; // Only looks at the top route; pops nothing.
    });
    return top is PopupRoute && top != ModalRoute.of(context);
  }

  void _play() {
    _playing?.cancel();
    _pulse.value = 0;
    _playing = Timer.periodic(_step, (timer) {
      // A dialog may open mid-pulse: stop there, on the resting V.
      final t = _underRootPopup()
          ? 1.0
          : timer.tick * _step.inMicroseconds / _length.inMicroseconds;
      _pulse.value = t.clamp(0.0, 1.0);
      if (t >= 1) timer.cancel();
    });
  }

  @override
  void didUpdateWidget(HomeScrollHint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.still == oldWidget.still) return;
    _next?.cancel();
    _playing?.cancel();
    _pulse.value = 1;
    _schedule(const Duration(seconds: 2));
  }

  @override
  void dispose() {
    _next?.cancel();
    _playing?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: AppStrings.of(context).text('home.shelf.below'),
    onPressed: widget.onPressed,
    // Preview hint-v2: a bare V over a faint glow. The app's icon-button
    // theme draws a bordered square; keep only its focus ring and hover wash.
    style: ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      shape: const WidgetStatePropertyAll(CircleBorder()),
      backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
      side: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.focused) ? null : BorderSide.none,
      ),
    ),
    icon: ValueListenableBuilder<double>(
      valueListenable: _pulse,
      builder: (context, t, _) {
        return SizedBox(
          width: 34,
          height: 30,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              const SizedBox(
                width: 40,
                height: 26,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [Colors.black26, Colors.transparent],
                    ),
                  ),
                ),
              ),
              if (t == 1 || t > .81)
                _v(t == 1 ? .55 : ((t - .81) / .14).clamp(0.0, 1.0) * .55)
              else
                for (final (start, top, end) in _pulseVs)
                  if (t >= start && t < end) _pulseV(t, start, top, end),
            ],
          ),
        );
      },
    ),
  );

  // Measured from hint-v2.mp4 (one pulse ~1.05 s): a bright V shows 6 px
  // above the resting one, a second 8 px below it a quarter in; after a third
  // both drift 5 px down and fade, then the resting V fades back in.
  static const _pulseVs = [(0.0, -6.0, .71), (.24, 2.0, .76)];

  Widget _pulseV(double t, double start, double top, double end) {
    final drift = t < .33 ? 0.0 : (t - .33) / (end - .33);
    return Transform.translate(
      offset: Offset(0, top + drift * 5),
      child: _v(.8 * (1 - drift), key: ValueKey(('home-hint-pulse', start))),
    );
  }

  Widget _v(double opacity, {Key? key}) => CustomPaint(
    key: key,
    size: const Size(25, 9),
    painter: _ChevronPainter(
      Colors.white.withValues(alpha: opacity.clamp(0.0, 1.0)),
    ),
  );
}

/// The preview's thin, wide V (25 x 9, about 1.5 px line).
class _ChevronPainter extends CustomPainter {
  const _ChevronPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(.75, .75)
        ..lineTo(size.width / 2, size.height - .75)
        ..lineTo(size.width - .75, .75),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.miter
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_ChevronPainter oldDelegate) => oldDelegate.color != color;
}

class HomeScrollCues extends StatelessWidget {
  const HomeScrollCues({required this.metrics, super.key});

  final ValueListenable<ScrollMetrics?> metrics;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ValueListenableBuilder<ScrollMetrics?>(
      valueListenable: metrics,
      builder: (context, value, _) {
        if (value == null || value.pixels <= 0 || value.maxScrollExtent <= 0) {
          return const SizedBox.shrink();
        }
        final viewport = value.viewportDimension;
        final full = viewport + value.maxScrollExtent;
        final rail = (viewport - 16).clamp(0.0, double.infinity);
        final thumb = rail * viewport / full;
        final top =
            rail * value.pixels.clamp(0.0, value.maxScrollExtent) / full;
        final ink = context.tokens.colors.textSecondary;
        return Stack(
          children: [
            if (value.extentAfter > 28)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 70,
                child: DecoratedBox(
                  key: const Key('home-lower-cue'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        context.tokens.colors.scrim.withValues(alpha: .6),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 8,
              right: 3,
              width: 3,
              height: rail,
              child: ColoredBox(
                key: const Key('home-position-rail'),
                color: ink.withValues(alpha: .12),
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: top,
                      height: thumb,
                      child: ColoredBox(color: ink.withValues(alpha: .55)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
