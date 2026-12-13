import 'package:flutter/widgets.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

/// The move between the default deck and the all-events page ("日历 ›",
/// "‹ 回到眼下"), after the motion notes (round 13, item 4): the deck with its
/// diagonal slides out to the left while the all-events glass slides in from
/// the right, brightening as it settles. Going back
/// plays the same move in reverse.
///
/// Durations and curves come from the motion tokens, which are zero when the
/// system asks for reduced motion, so the pages then switch at once. A close
/// the viewer did not ask for (an invalidated read, a closed session) also
/// switches at once.
class ActivityDeckSwitch extends StatefulWidget {
  const ActivityDeckSwitch({
    required this.deck,
    required this.history,
    required this.footerHeight,
    this.animateClose = false,
    super.key,
  });

  final Widget deck;
  final Widget? history;
  final double footerHeight;

  /// The viewer pressed "‹ 回到眼下": the close plays in reverse.
  final bool animateClose;

  @override
  State<ActivityDeckSwitch> createState() => _DeckSwitchState();
}

class _DeckSwitchState extends State<ActivityDeckSwitch>
    with SingleTickerProviderStateMixin {
  late final _move = AnimationController(
    vsync: this,
    value: widget.history == null ? 0 : 1,
  );
  late Widget? _shown = widget.history;

  @override
  void didUpdateWidget(ActivityDeckSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    final motion = context.tokens.motion;
    _move.duration = motion.surfaceEnter;
    _move.reverseDuration = motion.surfaceExit;
    if (widget.history case final history?) {
      _shown = history;
      if (oldWidget.history == null) _move.forward();
    } else if (oldWidget.history != null) {
      if (widget.animateClose && motion.surfaceExit > Duration.zero) {
        _move.reverse().whenCompleteOrCancel(() {
          if (mounted && widget.history == null) setState(() => _shown = null);
        });
      } else {
        _move.value = 0;
        _shown = null;
      }
    }
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.tokens.motion;
    final slide = CurvedAnimation(
      parent: _move,
      curve: motion.enterCurve,
      reverseCurve: motion.exitCurve,
    );
    final open = widget.history != null;
    return AnimatedBuilder(
      animation: _move,
      builder: (context, _) {
        final t = slide.value;
        final settled = _move.value == 1;
        // The deck leaves in the first half and the page arrives in the
        // second, so the two never show their text on top of each other.
        final leaving = const Interval(0, .5).transform(t);
        final arriving = const Interval(.4, 1).transform(t);
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: Offstage(
                offstage: open && settled,
                child: ExcludeFocus(
                  excluding: open,
                  child: TickerMode(
                    enabled: !open,
                    child: IgnorePointer(
                      ignoring: _move.value > 0,
                      child: FractionalTranslation(
                        translation: Offset(-.45 * leaving, 0),
                        child: Opacity(
                          opacity: 1 - leaving,
                          child: widget.deck,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_shown case final history?)
              Positioned.fill(
                bottom: widget.footerHeight,
                child: IgnorePointer(
                  ignoring: !open,
                  child: FractionalTranslation(
                    translation: Offset(.45 * (1 - arriving), 0),
                    child: Opacity(opacity: arriving, child: history),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
