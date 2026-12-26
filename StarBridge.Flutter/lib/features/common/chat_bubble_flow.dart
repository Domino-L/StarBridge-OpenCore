// C package motion update: entrance remains one-shot. The 5000-point skins
// also loop a shared five-second shimmer while visible, with motion enabled,
// TickerMode enabled, and the window resumed. Up to six visible bubbles keep
// their slots until ineligible. The newest waiting bubbles fill vacancies.
// The 3500-point skins are static.
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PathMetric;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'chat_bubble_skin.dart';

/// A single clock for the visible animated skins in the client window.
class ChatBubbleFlowClock with WidgetsBindingObserver {
  ChatBubbleFlowClock({this.enabled = true});

  // Widget suites using pumpAndSettle opt in via ChatBubbleFlowScope.
  static final shared = ChatBubbleFlowClock(
    enabled: Platform.environment['FLUTTER_TEST'] != 'true',
  );

  /// D392: at most three bubbles shimmer at once (was six).
  static const limit = 3;
  static const period = Duration(seconds: 5);

  /// How much of a cycle a newly joined slot counts as just started.
  static const settleSpan = .12;

  final bool enabled;
  late final Ticker _ticker = Ticker(_tick, debugLabel: 'Chat bubble flow');
  final _eligible = <ChatBubbleFlowSlot>{};
  final _active = <ChatBubbleFlowSlot>{};
  bool _focused = false;
  bool _selectionQueued = false;
  double _phase = 0;
  double _offset = 0;
  int _nextOrder = 0;
  final _holds = <Object>{};

  /// D392 (user: "需要注意性能"): every moving bubble pauses while any chat
  /// list scrolls, and resumes where it stopped.
  void hold(Object owner, bool held) {
    if (!enabled) return;
    final wasHeld = _holds.isNotEmpty;
    held ? _holds.add(owner) : _holds.remove(owner);
    if (wasHeld == _holds.isNotEmpty) return;
    if (_holds.isNotEmpty) {
      if (_ticker.isActive) {
        _offset = _phase;
        _ticker.stop();
      }
    } else if (_active.isNotEmpty && _focused) {
      _ticker.start();
    }
  }

  bool get paused => _holds.isNotEmpty;

  ChatBubbleFlowSlot createSlot() => ChatBubbleFlowSlot._(this, _nextOrder++);

  void _update(ChatBubbleFlowSlot slot, bool eligible) {
    if (!enabled) return;
    final wasEmpty = _eligible.isEmpty;
    final changed = eligible ? _eligible.add(slot) : _eligible.remove(slot);
    if (!changed && !eligible) return;
    if (!eligible && _active.remove(slot)) slot.value = null;
    final binding = WidgetsBinding.instance;
    if (wasEmpty && _eligible.isNotEmpty) {
      _focused = binding.lifecycleState == AppLifecycleState.resumed;
      binding.addObserver(this);
    } else if (_eligible.isEmpty) {
      binding.removeObserver(this);
      _stop();
      return;
    }
    _queueSelection();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _focused = state == AppLifecycleState.resumed;
    if (_focused) {
      _queueSelection();
    } else {
      _stop();
    }
  }

  void _queueSelection() {
    if (!_focused || _selectionQueued || _active.length == limit) return;
    _selectionQueued = true;
    // Collect all visibility reports for the frame before filling vacancies.
    scheduleMicrotask(() {
      _selectionQueued = false;
      if (!_focused || _eligible.isEmpty) return;
      final waiting = _eligible.difference(_active).toList()
        ..sort(_newestFirst);
      for (final slot in waiting.take(limit - _active.length)) {
        _active.add(slot);
        slot
          .._joinedAt = _phase
          .._settled = false
          ..value = _phase;
      }
      if (!_ticker.isActive && _active.isNotEmpty && _holds.isEmpty) {
        _ticker.start();
      }
    });
  }

  void _stop() {
    _ticker.stop();
    _phase = 0;
    _offset = 0;
    for (final slot in _active) {
      slot.value = null;
    }
    _active.clear();
  }

  // Newest first. Unconfirmed local messages (sending or failed) and bubbles
  // without a send time count as the newest; the local queue time stays for
  // display only. Equal times fall back
  // to the real position in the list: the lower on screen, the newer (chat
  // lists grow downwards). Mount order is unreliable there because reversed
  // lists mount their bottom rows first.
  static int _newestFirst(ChatBubbleFlowSlot a, ChatBubbleFlowSlot b) {
    final byTime = _timeKey(b).compareTo(_timeKey(a));
    if (byTime != 0) return byTime;
    final byPosition = (b._bottom?.call() ?? double.negativeInfinity).compareTo(
      a._bottom?.call() ?? double.negativeInfinity,
    );
    return byPosition != 0 ? byPosition : b._order.compareTo(a._order);
  }

  static int _timeKey(ChatBubbleFlowSlot slot) => slot._unconfirmed
      ? _untimedIsNewest
      : slot._sentAt?.microsecondsSinceEpoch ?? _untimedIsNewest;

  // Larger than any real timestamp in microseconds.
  static const _untimedIsNewest = 0x7fffffffffffffff;

  void _tick(Duration elapsed) {
    final cycle = period.inMicroseconds;
    _phase = ((elapsed.inMicroseconds / cycle) + _offset) % 1;
    for (final slot in _active) {
      if (!slot._settled && (_phase - slot._joinedAt) % 1 >= settleSpan) {
        slot._settled = true;
      }
      slot.value = _phase;
    }
  }
}

class ChatBubbleFlowScope extends InheritedWidget {
  const ChatBubbleFlowScope({
    required this.clock,
    required super.child,
    super.key,
  });

  final ChatBubbleFlowClock clock;

  static ChatBubbleFlowClock of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ChatBubbleFlowScope>()
          ?.clock ??
      ChatBubbleFlowClock.shared;

  @override
  bool updateShouldNotify(ChatBubbleFlowScope oldWidget) =>
      clock != oldWidget.clock;
}

class ChatBubbleFlowSlot extends ValueNotifier<double?> {
  ChatBubbleFlowSlot._(this._clock, this._order) : super(null);

  final ChatBubbleFlowClock _clock;
  final int _order;
  DateTime? _sentAt;
  bool _unconfirmed = false;
  bool _eligible = false;
  double? Function()? _bottom;
  double _joinedAt = 0;
  bool _settled = false;

  /// False for the first [ChatBubbleFlowClock.settleSpan] of a cycle after
  /// this slot started flowing, wherever the shared phase was then.
  bool get settled => _settled;

  /// Reports the bubble's current bottom edge in window coordinates, used to
  /// order bubbles with equal send times by their real place in the list.
  set position(double? Function()? bottom) => _bottom = bottom;

  void update({
    required bool visible,
    required bool enabled,
    DateTime? sentAt,
    bool unconfirmed = false,
  }) {
    final eligible = visible && enabled;
    if (_eligible == eligible &&
        (!eligible || (_sentAt == sentAt && _unconfirmed == unconfirmed))) {
      return;
    }
    _eligible = eligible;
    _sentAt = sentAt;
    _unconfirmed = unconfirmed;
    _clock._update(this, eligible);
  }

  @override
  void dispose() {
    _clock._update(this, false);
    super.dispose();
  }
}

class ChatBubbleFlowPainter extends CustomPainter {
  ChatBubbleFlowPainter({
    required this.phase,
    required this.color,
    required this.radius,
    required this.cut,
    required this.shape,
    this.flowPaint,
    this.quietOnJoin = false,
    this.layeredPlate,
  }) : super(repaint: layeredPlate ?? phase);

  /// A layered skin supplies only the animated foreground here.
  /// Its painter listens to both the entrance and this same phase.
  final CustomPainter? layeredPlate;

  final ValueListenable<double?> phase;
  final Color color;
  final BorderRadius radius;
  final double cut;
  final ChatBubbleShape? shape;
  final void Function(Canvas, RRect, double)? flowPaint;

  /// Paint nothing while a just-joined slot settles (夜幕之声: no glitch the
  /// moment a bubble starts flowing, even mid-cycle).
  final bool quietOnJoin;

  Size? _lastSize;
  PathMetric? _track;

  Path outlineFor(Size size) {
    final outline = radius.toRRect((Offset.zero & size).deflate(1.5));
    return shape?.call(outline) ?? chatBubbleOutline(outline, cut);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (layeredPlate case final plate?) {
      plate.paint(canvas, size);
      return;
    }
    final progress = phase.value;
    if (progress == null || size.shortestSide <= 10) return;
    final slot = phase;
    if (quietOnJoin && slot is ChatBubbleFlowSlot && !slot.settled) return;
    if (flowPaint case final own?) {
      own(canvas, radius.toRRect(Offset.zero & size), progress);
      return;
    }
    if (_lastSize != size) {
      _lastSize = size;
      _track = outlineFor(size).computeMetrics().first;
    }
    final track = _track!;
    final head = progress * track.length;
    final step = track.length * .009;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.7;
    // Taper the light along the contour, including when it crosses the seam.
    for (var i = 0; i < 9; i++) {
      final start = (head - (i + 1) * step) % track.length;
      final end = start + step + .3;
      paint.color = color.withValues(alpha: .47 * (1 - i / 9));
      canvas.drawPath(track.extractPath(start, end), paint);
      if (end > track.length) {
        canvas.drawPath(track.extractPath(0, end - track.length), paint);
      }
    }
  }

  @override
  bool shouldRepaint(ChatBubbleFlowPainter oldDelegate) =>
      oldDelegate.layeredPlate != layeredPlate ||
      oldDelegate.phase != phase ||
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.cut != cut ||
      oldDelegate.shape != shape ||
      oldDelegate.flowPaint != flowPaint ||
      oldDelegate.quietOnJoin != quietOnJoin;
}
