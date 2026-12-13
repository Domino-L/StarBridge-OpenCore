import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../../platform/window/window_chrome_port.dart';

/// 12-05 用户定：顶栏上除了按钮和输入框都能拖动窗口，双击最大化／还原。
///
/// "Draggable" is the bar minus its controls, decided at the press rather than
/// by listing cells: a press whose hit path, inside the bar, holds no gesture
/// listener of its own (buttons, inputs, menus, the brand) belongs to the
/// window. Decorations, labels, dividers, the account card's background and
/// the gaps between buttons all count as bar. The pointer is watched without
/// joining the gesture arena, so controls behave exactly as before.
class TopBarWindowDrag extends StatefulWidget {
  const TopBarWindowDrag({
    required this.windowChrome,
    required this.child,
    super.key,
  });

  final WindowChromePort windowChrome;
  final Widget child;

  /// Whether a press at [position] (global) lands on a control inside the bar
  /// whose render object is [bar]. Shared with the point-by-point test.
  static bool isControlAt(RenderObject bar, Offset position, int viewId) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, position, viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (identical(target, bar)) return false;
      // Every gesture detector (InkWell, buttons, text fields, scroll
      // views) is a RawGestureDetector, whose listener always takes
      // pan-zoom starts. A tooltip's listener only watches pointer downs and
      // claims nothing, so a passive capsule under a tooltip still drags.
      if (target is RenderPointerListener &&
          target.onPointerPanZoomStart != null) {
        return true;
      }
    }
    return false;
  }

  @override
  State<TopBarWindowDrag> createState() => _TopBarWindowDragState();
}

class _TopBarWindowDragState extends State<TopBarWindowDrag> {
  final _bar = GlobalKey();
  int? _pointer;
  Offset _down = Offset.zero;
  // Set on a click on the bar; cleared when the double-click time runs out.
  Timer? _secondClick;
  Offset _lastUpAt = Offset.zero;

  @override
  void dispose() {
    _secondClick?.cancel();
    super.dispose();
  }

  bool _eligible(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryMouseButton) {
      return false;
    }
    final bar = _bar.currentContext?.findRenderObject();
    if (bar == null) return false;
    return !TopBarWindowDrag.isControlAt(bar, event.position, event.viewId);
  }

  void _onDown(PointerDownEvent event) {
    final second = _secondClick?.isActive ?? false;
    _secondClick?.cancel();
    _secondClick = null;
    if (_pointer != null || !_eligible(event)) return;
    if (second && (event.position - _lastUpAt).distance <= kDoubleTapSlop) {
      unawaited(widget.windowChrome.toggleMaximize());
      return;
    }
    _pointer = event.pointer;
    _down = event.position;
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    if ((event.position - _down).distance <= kTouchSlop) return;
    _pointer = null;
    unawaited(widget.windowChrome.beginDrag());
  }

  void _onUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _lastUpAt = event.position;
    _secondClick = Timer(kDoubleTapTimeout, () => _secondClick = null);
  }

  void _onCancel(PointerCancelEvent event) {
    if (event.pointer == _pointer) _pointer = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
    key: _bar,
    behavior: HitTestBehavior.opaque,
    onPointerDown: _onDown,
    onPointerMove: _onMove,
    onPointerUp: _onUp,
    onPointerCancel: _onCancel,
    child: widget.child,
  );
}
