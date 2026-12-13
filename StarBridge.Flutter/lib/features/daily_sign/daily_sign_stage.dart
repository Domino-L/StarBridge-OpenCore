import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../design_system/styles/daily_sign_palette.dart';
import 'daily_sign_controller.dart';
import 'daily_sign_motion.dart';
import 'daily_sign_strip.dart';
import 'daily_sign_wordbook.dart';

/// The strip of the draw area.
///
/// It rests until the tap, starts rolling on the very next frame while the
/// draw request is still on its way, and keeps rolling for as long as the host
/// takes. When the sign arrives it rolls on for at least
/// [DailySignSpin.minimum] and then hands off to the reveal at the same place
/// and speed. When the draw fails it slows to a stop on a card. With reduced
/// motion it never moves: the area waits and the result replaces it.
final class DailySignStage extends StatefulWidget {
  const DailySignStage({
    required this.controller,
    required this.language,
    required this.scale,
    required this.still,
    required this.settled,
    required this.slow,
    super.key,
  });

  final DailySignController controller;
  final int language;
  final double scale;
  final bool still;

  /// The controller's draw count once the strip has finished showing that
  /// draw (stopped, revealed, or never moved under reduced motion). Raised
  /// after the frame; the tap raises the controller's count at once.
  final ValueNotifier<int> settled;

  /// True once the strip has rolled for [DailySignSpin.slowAfter] without a
  /// reply, so the caption can say the network is slow.
  final ValueNotifier<bool> slow;

  @override
  State<DailySignStage> createState() => _DailySignStageState();
}

final class _DailySignStageState extends State<DailySignStage>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  Duration _now = Duration.zero;
  double _anchor = 0;

  DailySignSpin? _spin;
  Duration _spinAt = Duration.zero;
  bool _stopping = false;
  late int _seenDraws = controller.drawCount;
  DailySignSettle? _settle;
  Duration _settleAt = Duration.zero;
  double? _rest;
  List<String>? _restCards;
  DailySignMotion? _ticket, _run;
  Duration _runAt = Duration.zero;

  DailySignController get controller => widget.controller;
  bool get _moving => _spin != null || _settle != null || _run != null;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(DailySignStage old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    final owner = controller, ticket = _ticket;
    if (ticket != null) {
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => owner.finishReveal(ticket),
      );
    }
    _ticker.dispose();
    super.dispose();
  }

  int _ms(Duration since) => (_now - since).inMilliseconds;

  void _sync() {
    final phase = controller.phase;
    final tapped = controller.drawCount != _seenDraws;
    _seenDraws = controller.drawCount;
    if (tapped && !widget.still && _spin == null && _run == null) {
      _settle = null;
      _start();
      _spin = DailySignSpin(start: _rest ?? _anchor, cards: _restCards);
      _spinAt = _now;
    }
    // Not an else: a failure can already be back on the frame the roll starts.
    if (_spin != null && phase == DailySignPhase.ready) {
      // The draw came back without a sign. Like a sign, it lets the roll run
      // its minimum first (an instant error must not twitch the strip), then
      // the strip slows down and stops on a card.
      _stopping = true;
      _stopWhenDue();
    }
    final motion = controller.motion;
    if (motion != null && !identical(motion, _ticket)) {
      _ticket = motion;
      if (_spin == null) {
        // Not rolling (the draw was started elsewhere): play it from the top.
        _start();
        _run = motion;
        _runAt = _now;
      }
    }
    _publish();
  }

  void _stopWhenDue() {
    final spin = _spin;
    if (!_stopping || spin == null) return;
    final ms = _ms(_spinAt);
    if (ms < DailySignSpin.minimum.inMilliseconds) return;
    final settle = spin.settle(ms);
    _stopping = false;
    _spin = null;
    _restCards = spin.cards;
    if (settle.duration <= 0) {
      _rest = settle.to;
    } else {
      _settle = settle;
      _settleAt = _now;
    }
  }

  void _start() {
    if (_ticker.isActive) return;
    _now = Duration.zero;
    _spinAt = _settleAt = _runAt = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    _now = elapsed;
    _stopWhenDue();
    if (_spin case final spin? when _ticket != null) {
      final ms = _ms(_spinAt);
      if (ms >= DailySignSpin.minimum.inMilliseconds) {
        _run = _ticket!.continueFrom(
          spin,
          spin.positionAt(ms),
          spin.velocityAt(ms),
        );
        _runAt = _now;
        _spin = null;
      }
    }
    if (_run case final run? when _now - _runAt >= run.duration) {
      final ticket = _ticket!;
      _run = _ticket = null;
      _rest = _restCards = null;
      _ticker.stop();
      _publish();
      controller.finishReveal(ticket);
      return;
    }
    if (_settle case final settle? when _ms(_settleAt) >= settle.duration) {
      _rest = settle.to;
      _settle = null;
    }
    if (!_moving) _ticker.stop();
    _publish();
    setState(() {});
  }

  // Listeners of these rebuild other widgets, so never notify mid-build.
  void _publish() {
    final phase = controller.phase;
    final done =
        !_moving &&
        phase != DailySignPhase.drawing &&
        phase != DailySignPhase.revealing;
    final settled = done ? controller.drawCount : widget.settled.value;
    final slow =
        _spin != null &&
        _ticket == null &&
        !_stopping &&
        _now - _spinAt >= DailySignSpin.slowAfter;
    if (widget.settled.value == settled && widget.slow.value == slow) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.settled.value = settled;
      widget.slow.value = slow;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = widget.scale;
      _anchor = (box.maxWidth - 66.56 * scale) / (81.92 * scale * 2);
      final words = controller.baseWords;
      DailySignStrip roll(List<String> cards, double position) =>
          DailySignStrip(
            language: widget.language,
            words: words,
            scale: scale,
            cards: cards,
            frame: DailySignFrame.rolling(position),
          );
      if (_run case final run?) {
        final result = controller.presentation(widget.language);
        final duration = run.duration.inMicroseconds;
        final frame = run.at(
          duration <= 0 ? 1 : (_now - _runAt).inMicroseconds / duration,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            DailySignStrip(
              language: widget.language,
              words: result?.baseWords ?? words,
              scale: scale,
              result: result,
              motion: run,
              frame: frame,
            ),
            if (frame.reconnecting)
              Positioned(
                bottom: 9,
                right: 12,
                child: Text(
                  dailySignText(
                    widget.language,
                    '正在重新连接…',
                    '正在重新連線…',
                    'Reconnecting…',
                  ),
                  style: const TextStyle(color: DailySignPalette.text),
                ),
              ),
          ],
        );
      }
      if (_spin case final spin?) {
        return roll(spin.cards, spin.positionAt(_ms(_spinAt)));
      }
      if (_settle case final settle?) {
        return roll(_restCards!, settle.at(_ms(_settleAt)));
      }
      if (_rest case final rest?) return roll(_restCards!, rest);
      return DailySignStrip(
        language: widget.language,
        words: words,
        scale: scale,
      );
    },
  );
}
