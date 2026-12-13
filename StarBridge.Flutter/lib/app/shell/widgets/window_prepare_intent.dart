import 'dart:async';

import 'package:flutter/widgets.dart';

/// One dormant dwell timer per button, with no rebuilds or scheduler work.
class WindowPrepareIntent extends StatefulWidget {
  const WindowPrepareIntent({required this.child, this.prepare, super.key});

  final Widget child;
  final Future<void> Function()? prepare;

  @override
  State<WindowPrepareIntent> createState() => _WindowPrepareIntentState();
}

class _WindowPrepareIntentState extends State<WindowPrepareIntent> {
  Timer? _timer;
  bool _hovered = false, _focused = false;

  void _update() {
    _timer?.cancel();
    _timer = null;
    if ((!_hovered && !_focused) || widget.prepare == null) return;
    _timer = Timer(const Duration(milliseconds: 150), () async {
      _timer = null;
      try {
        await widget.prepare?.call();
      } catch (_) {
        // Speculative preparation never changes the normal open/error flow.
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) {
      _hovered = true;
      _update();
    },
    onExit: (_) {
      _hovered = false;
      _update();
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        _focused = focused;
        _update();
      },
      child: widget.child,
    ),
  );
}
