import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../controls/semantic_action_style.dart';
import '../tokens/starbridge_tokens.dart';

const starBridgeSnackBarMaxWidth = 520.0;
const starBridgeSnackBarBottomInset = 32.0;

Color starBridgeSnackBarColor(ThemeData theme, ActionTone tone) {
  final colors = theme.extension<StarBridgeTokens>()?.colors;
  final scheme = theme.colorScheme;
  return switch (tone) {
    ActionTone.success => colors?.success ?? scheme.primary,
    ActionTone.info => colors?.info ?? scheme.primary,
    ActionTone.warning => colors?.warning ?? scheme.tertiary,
    ActionTone.danger => colors?.danger ?? scheme.error,
  };
}

TextStyle starBridgeSnackBarTextStyle(TextStyle? base, Color color) =>
    (base ?? const TextStyle()).copyWith(
      color: color,
      fontSize: 14,
      letterSpacing: 0.3,
    );

class StarBridgeSnackBarBrackets extends RoundedRectangleBorder {
  const StarBridgeSnackBarBrackets(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final length = math.min(9.0, rect.shortestSide / 2);
    if (length > 0) {
      paintBrackets(
        canvas,
        rect,
        color: color,
        length: length,
        width: math.min(1.5, length),
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is StarBridgeSnackBarBrackets && other.color == color;

  @override
  int get hashCode => Object.hash(runtimeType, color);

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is StarBridgeSnackBarBrackets
      ? StarBridgeSnackBarBrackets(Color.lerp(a.color, color, t)!)
      : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is StarBridgeSnackBarBrackets
      ? StarBridgeSnackBarBrackets(Color.lerp(color, b.color, t)!)
      : super.lerpTo(b, t);
}

class StarBridgeSnackBarStatusIcon extends StatelessWidget {
  const StarBridgeSnackBarStatusIcon({
    required this.tone,
    required this.color,
    super.key,
  });

  final ActionTone tone;
  final Color color;

  // Preview C (D41): bare strokes, no ring: a check, an `i`, or a `!`.
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: const Size.square(14),
      painter: _StatusGlyphPainter(tone, color),
    ),
  );
}

class _StatusGlyphPainter extends CustomPainter {
  const _StatusGlyphPainter(this.tone, this.color);

  final ActionTone tone;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.square;
    switch (tone) {
      case ActionTone.success:
        canvas.drawPath(
          Path()
            ..moveTo(w * .18, w * .52)
            ..lineTo(w * .42, w * .74)
            ..lineTo(w * .84, w * .28),
          paint,
        );
      case ActionTone.info:
        canvas.drawLine(Offset(w / 2, w * .44), Offset(w / 2, w * .82), paint);
        canvas.drawLine(Offset(w / 2, w * .2), Offset(w / 2, w * .28), paint);
      case ActionTone.warning || ActionTone.danger:
        canvas.drawLine(Offset(w / 2, w * .16), Offset(w / 2, w * .58), paint);
        canvas.drawLine(Offset(w / 2, w * .74), Offset(w / 2, w * .84), paint);
    }
  }

  @override
  bool shouldRepaint(_StatusGlyphPainter old) =>
      old.tone != tone || old.color != color;
}

class StarBridgeTimedSnackBarContent extends StatefulWidget {
  const StarBridgeTimedSnackBarContent({
    required this.duration,
    required this.child,
    this.tone,
    this.startOnVisible = false,
    this.hovered,
    this.animation,
    super.key,
  });

  final Duration duration;
  final Widget child;
  final ActionTone? tone;
  final bool startOnVisible;
  final ValueNotifier<bool>? hovered;
  final Animation<double>? animation;

  @override
  State<StarBridgeTimedSnackBarContent> createState() =>
      _StarBridgeTimedSnackBarContentState();
}

class _StarBridgeTimedSnackBarContentState
    extends State<StarBridgeTimedSnackBarContent> {
  // A plain periodic timer, not a ticker: the line steps every [_tick], so
  // the bar never keeps the frame pipeline busy while it waits.
  static const _tick = Duration(milliseconds: 50);
  Timer? _timer;
  Duration _elapsed = Duration.zero;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.hovered?.addListener(_sync);
    widget.animation?.addStatusListener(_statusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  void _statusChanged(AnimationStatus status) => _sync();

  bool get _holds =>
      (widget.hovered?.value ?? false) ||
      MediaQuery.accessibleNavigationOf(context) ||
      (widget.startOnVisible &&
          widget.animation != null &&
          !widget.animation!.isCompleted) ||
      widget.animation?.status == AnimationStatus.reverse;

  void _sync() {
    if (_closed) return;
    if (_holds) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(_tick, (_) => _step());
    }
  }

  void _step() {
    if (!mounted || _closed) return;
    setState(() => _elapsed += _tick);
    if (_elapsed < widget.duration) return;
    _closed = true;
    _timer?.cancel();
    _timer = null;
    ScaffoldMessenger.maybeOf(context)
        ?.hideCurrentSnackBar(reason: SnackBarClosedReason.timeout);
  }

  @override
  void dispose() {
    widget.hovered?.removeListener(_sync);
    widget.animation?.removeStatusListener(_statusChanged);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = widget.tone ?? ActionTone.info;
    final accent = starBridgeSnackBarColor(Theme.of(context), tone);
    final reduced =
        InteractionScope.maybeOf(context)?.reduceMotion ??
        MediaQuery.disableAnimationsOf(context);
    final remaining = widget.duration > Duration.zero
        ? (1 - _elapsed.inMicroseconds / widget.duration.inMicroseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    return Row(
      children: [
        StarBridgeSnackBarStatusIcon(tone: tone, color: accent),
        const SizedBox(width: 8),
        Expanded(
          child: Stack(
            children: [
              Padding(
                padding: EdgeInsets.only(bottom: reduced ? 0 : 6),
                child: widget.child,
              ),
              if (!reduced)
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: 0,
                  height: 1.5,
                  child: SizedBox(
                    key: const Key('timed-snack-bar-remaining'),
                    child: FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: remaining,
                      child: ColoredBox(color: accent.withValues(alpha: 0.8)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
