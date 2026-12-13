import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'community_chat_holo_effects.dart';

/// The holo send button "charges" from left to right once there is something
/// to send (220 ms) and drains when the draft empties (user 2026-10-29).
/// [idle] is the same button without an action, drawn underneath.
class CommunityChatSendCharge extends StatelessWidget {
  const CommunityChatSendCharge({
    required this.charged,
    required this.idle,
    required this.child,
    super.key,
  });

  final bool charged;
  final Widget idle, child;

  @override
  Widget build(BuildContext context) {
    final reduce = resolveStarBridgeInteraction(context).reduceMotion;
    final light = communityChatHoloLight(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: charged ? 1 : 0),
      duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, value, child) => Stack(
        fit: StackFit.passthrough,
        children: [
          if (value < 1) ExcludeSemantics(child: IgnorePointer(child: idle)),
          ClipRect(clipper: _Charge(value), child: child),
          if (value > 0 && value < 1)
            Positioned.fill(
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: value,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(width: 2, color: light),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Charge extends CustomClipper<Rect> {
  const _Charge(this.value);
  final double value;
  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * value, size.height);
  @override
  bool shouldReclip(_Charge old) => old.value != value;
}

/// D543 (方向 A 清晰回执): on focus an accent underline grows from the
/// centre of the field (180 ms) and shrinks back on blur. Nothing runs
/// while typing. Reduced motion shows the line at once.
class CommunityChatFocusLine extends StatelessWidget {
  const CommunityChatFocusLine({
    required this.focus,
    required this.child,
    super.key,
  });

  final FocusNode focus;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduce = resolveStarBridgeInteraction(context).reduceMotion;
    final accent = context.tokens.colors.accent;
    return ListenableBuilder(
      listenable: focus,
      child: child,
      builder: (context, child) => TweenAnimationBuilder<double>(
        tween: Tween(end: focus.hasFocus ? 1 : 0),
        duration: reduce ? Duration.zero : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: child,
        builder: (context, value, child) => CustomPaint(
          foregroundPainter: _FocusLinePainter(value, accent),
          child: child,
        ),
      ),
    );
  }
}

class _FocusLinePainter extends CustomPainter {
  const _FocusLinePainter(this.value, this.color);
  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (value <= 0) return;
    final half = size.width / 2 * value;
    canvas.drawRect(
      Rect.fromLTRB(
        size.width / 2 - half,
        size.height - 2,
        size.width / 2 + half,
        size.height,
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_FocusLinePainter old) =>
      old.value != value || old.color != color;
}
