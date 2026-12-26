import 'dart:async';

import 'package:flutter/gestures.dart' show PointerEvent, kPrimaryButton, kTouchSlop;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../platform/window/native_viewport_visibility.dart';

/// A page can supply the callback across its history/layout widgets.
class UserFocusReadScope extends InheritedWidget {
  const UserFocusReadScope({
    required this.onUserFocus,
    required super.child,
    super.key,
  });

  final VoidCallback onUserFocus;

  static VoidCallback? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<UserFocusReadScope>()
      ?.onUserFocus;

  @override
  bool updateShouldNotify(UserFocusReadScope oldWidget) =>
      onUserFocus != oldWidget.onUserFocus;
}

/// A primary press (confirmed release for scoped editors) or Tab traversal.
/// Keep the existing field node, selection, IME and shortcut dispatch intact.
class UserFocusReadTrigger extends StatefulWidget {
  const UserFocusReadTrigger({
    required this.focus,
    required this.onUserFocus,
    required this.child,
    this.confirmTapScope,
    super.key,
  });

  final FocusNode focus;
  final Object? confirmTapScope;
  final VoidCallback? onUserFocus;
  final Widget child;

  @override
  State<UserFocusReadTrigger> createState() => _UserFocusReadTriggerState();
}

class _UserFocusReadTriggerState extends State<UserFocusReadTrigger> {
  int? _pointer;
  Offset _start = Offset.zero;

  @override
  void didUpdateWidget(UserFocusReadTrigger oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.confirmTapScope != widget.confirmTapScope ||
        oldWidget.focus != widget.focus ||
        widget.onUserFocus == null) {
      _pointer = null;
    }
  }

  bool _inside(PointerEvent event) {
    final box = context.findRenderObject();
    return box is RenderBox &&
        (Offset.zero & box.size).contains(event.localPosition) &&
        (event.position - _start).distance <= kTouchSlop;
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  bool get _active =>
      widget.onUserFocus != null &&
      widget.focus.canRequestFocus &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      NativeViewportScope.isActive(context) &&
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  KeyEventResult _onKey(KeyEvent event) {
    final node = widget.focus;
    if (event.logicalKey == LogicalKeyboardKey.tab &&
        (event is KeyDownEvent || event is KeyRepeatEvent) &&
        !node.hasPrimaryFocus &&
        _active) {
      // Traversal schedules its focus change later in this same dispatch.
      // Check after that microtask, never retain Tab until the next frame.
      scheduleMicrotask(() {
        scheduleMicrotask(() {
          if (mounted && node == widget.focus && node.hasPrimaryFocus && _active) {
            widget.onUserFocus!();
          }
        });
      });
    }
    return KeyEventResult.ignored;
  }

  void _move(PointerEvent event) {
    if (event.pointer == _pointer && !_inside(event)) _pointer = null;
  }

  void _cancel(PointerEvent event) {
    if (event.pointer == _pointer) _pointer = null;
  }

  void _up(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    if (_inside(event) && _active) widget.onUserFocus!();
  }

  @override
  Widget build(BuildContext context) => widget.onUserFocus == null
      ? widget.child
      : Listener(
          onPointerDown: (event) {
            if (event.buttons != kPrimaryButton || !_active) return;
            if (widget.confirmTapScope == null) {
              widget.onUserFocus!();
              return;
            }
            _pointer = event.pointer;
            _start = event.position;
          },
          onPointerMove: widget.confirmTapScope == null ? null : _move,
          onPointerCancel: widget.confirmTapScope == null ? null : _cancel,
          onPointerUp: widget.confirmTapScope == null ? null : _up,
          child: widget.child,
        );
}
