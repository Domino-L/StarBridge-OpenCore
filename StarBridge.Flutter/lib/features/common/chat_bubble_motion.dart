import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'chat_bubble_flow.dart';
import 'chat_bubble_layers.dart';
import 'chat_bubble_skin.dart';
import 'chat_bubble_visibility.dart';

/// D392: an entrance plays only for a message this recent (just arrived or
/// just sent); history, older pages and reopened conversations stay still.
const chatBubbleEntranceFresh = Duration(seconds: 20);

// User 11-30 (乙): no five-minute limit any more. The newest three moving
// bubbles on screen flow, yours and others' together (chat_bubble_flow.dart).

class ChatBubbleMotion extends StatefulWidget {
  const ChatBubbleMotion({
    required this.description,
    required this.borderRadius,
    required this.child,
    this.claimEntrance,
    this.claimSlot,
    this.paintAccent,
    this.cornerCut = 0,
    this.shape,
    this.sentAt,
    this.unconfirmed = false,
    super.key,
  });

  final ChatBubbleMotionDescription description;
  final BorderRadius borderRadius;
  final Widget child;
  final bool Function()? claimEntrance;

  /// One entrance per burst of arrivals (the skin source's slot).
  final bool Function()? claimSlot;
  final ChatBubbleAccent? paintAccent;
  final double cornerCut;
  final ChatBubbleShape? shape;
  final DateTime? sentAt;

  /// A local message still sending or failed: it is the newest for flow
  /// slots even though it carries the earlier local queue time.
  final bool unconfirmed;

  @override
  State<ChatBubbleMotion> createState() => _ChatBubbleMotionState();
}

class _ChatBubbleMotionState extends State<ChatBubbleMotion>
    with TickerProviderStateMixin {
  late final _entrance = AnimationController(vsync: this, value: 1)
    ..addListener(_finishLayeredEntry);

  // Flutter's linear simulation finishes strictly after its duration. Do
  // not schedule another tick when the exact last frame has already landed.
  void _finishLayeredEntry() {
    if (widget.description.layers != null &&
        _entrance.isAnimating &&
        _entrance.value == 1) {
      _entrance.stop(canceled: false);
    }
  }

  late final _hover = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 150),
  );
  bool _visible = false;
  bool _seen = false;
  bool _awaitingConfirm = false;
  bool _enabled = false;
  ChatBubbleFlowClock? _clock;
  ChatBubbleFlowSlot? _flow;
  ValueListenable<bool>? _scrolling;

  void _scrollChanged() => _clock?.hold(this, _scrolling?.value ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final clock = ChatBubbleFlowScope.of(context);
    if (_clock != clock) {
      _clock?.hold(this, false);
      _flow?.dispose();
      _clock = clock;
      _flow = clock.createSlot()..position = _bottomEdge;
    }
    final scrolling = Scrollable.maybeOf(context)?.position.isScrollingNotifier;
    if (!identical(scrolling, _scrolling)) {
      _scrolling?.removeListener(_scrollChanged);
      _clock?.hold(this, false);
      _scrolling = scrolling?..addListener(_scrollChanged);
    }
    // R1 P2-1: a bubble mounted mid-scroll (or after a clock swap) holds at
    // once instead of waiting for the next scroll change.
    _scrollChanged();
    _enabled =
        !MediaQuery.disableAnimationsOf(context) &&
        (InteractionScope.maybeOf(context)?.animates ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (!_enabled) _stop();
    _updateFlow();
  }

  @override
  void didUpdateWidget(ChatBubbleMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_awaitingConfirm && !widget.unconfirmed) {
      _awaitingConfirm = false;
      if (_visible) _enter(fresh: true);
    }
    _updateFlow();
  }

  double? _bottomEdge() {
    if (!mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset(0, box.size.height)).dy;
  }

  void _updateFlow() {
    _flow?.update(
      visible: _visible,
      // Any age: the shared clock lets the newest three on screen flow.
      enabled: _enabled && widget.description.flowColor != null,
      sentAt: widget.sentAt,
      unconfirmed: widget.unconfirmed,
    );
  }

  Widget _withFlow(Widget bubble) {
    final color = widget.description.flowColor;
    if (color == null) return bubble;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        bubble,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: ChatBubbleFlowPainter(
                  phase: _flow!,
                  color: color,
                  radius: widget.borderRadius,
                  cut: widget.cornerCut,
                  shape: widget.description.flowShape ?? widget.shape,
                  flowPaint: widget.description.flowPaint,
                  quietOnJoin: widget.description.quietOnJoin,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _stop() {
    _entrance.value = 1;
    _hover.value = 0;
  }

  // Visibility reports after layout. The visibility widget also reports
  // detachment, when no further animation is needed.
  void _onVisibility(bool visible) {
    _visible = visible;
    _updateFlow();
    if (!visible) {
      _stop();
      return;
    }
    if (_seen) return;
    _seen = true;
    // D392: a message still sending plays once it is confirmed.
    if (widget.unconfirmed) {
      _awaitingConfirm = true;
      return;
    }
    _enter(fresh: _fresh(widget.sentAt));
  }

  /// D392 entrance rules: only a message that just arrived or was just sent,
  /// only in the foreground, one per burst, never replayed or caught up.
  void _enter({required bool fresh}) {
    final first = widget.claimEntrance?.call() ?? true;
    final foreground = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed => true,
      _ => false,
    };
    if (!_enabled ||
        !first ||
        !fresh ||
        !foreground ||
        widget.description.entranceDuration <= Duration.zero ||
        !(widget.claimSlot?.call() ?? true)) {
      return;
    }
    _entrance.duration = widget.description.entranceDuration;
    _entrance.forward(from: 0);
  }

  static bool _fresh(DateTime? sentAt) =>
      sentAt != null &&
      DateTime.now().difference(sentAt).abs() <= chatBubbleEntranceFresh;

  @override
  void dispose() {
    _scrolling?.removeListener(_scrollChanged);
    _clock?.hold(this, false);
    _flow?.dispose();
    _entrance.dispose();
    _hover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ChatBubbleVisibility(
    onChanged: _onVisibility,
    child: MouseRegion(
      opaque: false,
      onEnter: (_) {
        if (_enabled && _visible) _hover.forward();
      },
      onExit: (_) {
        if (_enabled && _visible) _hover.reverse();
      },
      child: AnimatedBuilder(
        animation: _hover,
        child: widget.description.layers != null
            ? BubbleTimeline(
                entry: _entrance,
                phase: _flow!,
                child: widget.child,
              )
            : _withFlow(
                CustomPaint(
                  foregroundPainter: _BubbleSweep(
                    _entrance,
                    widget.description.sweepColor,
                    widget.borderRadius,
                    widget.paintAccent,
                    widget.cornerCut,
                    widget.shape,
                  ),
                  child: widget.child,
                ),
              ),
        builder: (context, child) => Transform.translate(
          offset: Offset(
            0,
            -widget.description.hoverLift *
                Curves.easeOut.transform(_hover.value),
          ),
          child: child,
        ),
      ),
    ),
  );
}

class _BubbleSweep extends CustomPainter {
  _BubbleSweep(
    this.progress,
    this.color,
    this.radius,
    this.accent,
    this.cut,
    this.shape,
  ) : super(repaint: progress);

  final Animation<double> progress;
  final Color color;
  final BorderRadius radius;
  final ChatBubbleAccent? accent;
  final double cut;
  final ChatBubbleShape? shape;

  @override
  void paint(Canvas canvas, Size size) {
    final value = progress.value;
    final custom = accent;
    if (custom != null) {
      paintChatBubbleAccent(
        canvas,
        size,
        radius,
        cut,
        custom,
        value,
        shape: shape,
      );
      return;
    }
    if (value <= 0 || value >= 1 || size.width <= 2 || size.height <= 2) {
      return;
    }
    final bounds = (Offset.zero & size).deflate(1);
    final center = -1.5 + 3 * value;
    final shader = LinearGradient(
      begin: Alignment(center - .45, 0),
      end: Alignment(center + .45, 0),
      colors: [color.withValues(alpha: 0), color, color.withValues(alpha: 0)],
    ).createShader(bounds);
    final outline = radius.toRRect(bounds);
    final paint = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    if (shape case final customShape?) {
      canvas.drawPath(customShape(outline), paint);
    } else {
      canvas.drawRRect(outline, paint);
    }
  }

  @override
  bool shouldRepaint(_BubbleSweep oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.accent != accent ||
      oldDelegate.cut != cut ||
      oldDelegate.shape != shape ||
      oldDelegate.progress != progress;
}

void paintChatBubbleAccent(
  Canvas canvas,
  Size size,
  BorderRadius radius,
  double cut,
  ChatBubbleAccent accent,
  double progress, {
  ChatBubbleShape? shape,
}) {
  if (size.shortestSide <= 10) return;
  final outline = radius.toRRect(Offset.zero & size);
  canvas.save();
  canvas.clipPath(shape?.call(outline) ?? chatBubbleOutline(outline, cut));
  accent(canvas, outline, progress);
  canvas.restore();
}
