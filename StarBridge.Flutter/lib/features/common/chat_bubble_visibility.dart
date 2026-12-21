import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Tests the actual painted rectangle, including every ancestor's paint clip.
class ChatBubbleVisibility extends StatefulWidget {
  const ChatBubbleVisibility({
    required this.onChanged,
    this.onVisible,
    required this.child,
    super.key,
  });

  final ValueChanged<bool> onChanged;

  /// A skin may resolve after the row entered the viewport. Check the
  /// current clip again before starting its optional one-shot read.
  final VoidCallback? onVisible;
  final Widget child;

  @override
  State<ChatBubbleVisibility> createState() => _ChatBubbleVisibilityState();
}

class _ChatBubbleVisibilityState extends State<ChatBubbleVisibility> {
  final _positions = <ScrollPosition>[];
  bool _queued = false;
  bool _visible = false;
  bool _enabled = true;
  bool _checkVisibleAction = false;

  @override
  void didUpdateWidget(ChatBubbleVisibility oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onVisible != null && widget.onVisible != oldWidget.onVisible) {
      _checkVisibleAction = true;
      _queueCheck();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = TickerMode.valuesOf(context).enabled;
    _unlisten();
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      final position = scrollable.position;
      position.addListener(_queueCheck);
      _positions.add(position);
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    _queueCheck();
  }

  void _unlisten() {
    for (final position in _positions) {
      position.removeListener(_queueCheck);
    }
    _positions.clear();
  }

  void _queueCheck() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      final visible = _enabled && box is RenderBox && _isVisible(box);
      final changed = visible != _visible;
      if (changed) {
        _visible = visible;
        widget.onChanged(visible);
      }
      if (visible && (changed || _checkVisibleAction)) widget.onVisible?.call();
      _checkVisibleAction = false;
    });
  }

  bool _isVisible(RenderBox box) {
    if (!box.attached || !box.hasSize || box.size.isEmpty) return false;
    RenderObject child = box;
    while (child.parent != null) {
      final parent = child.parent!;
      // Compare against the window in logical pixels. The root view's own
      // transform scales by the device pixel ratio, while its size is logical,
      // so on scaled displays (e.g. 150 %) the lower part of the window would
      // otherwise count as off screen.
      if (parent is RenderView && child is RenderBox) {
        return (Offset.zero & child.size).overlaps(
          MatrixUtils.transformRect(box.getTransformTo(child), box.paintBounds),
        );
      }
      if (parent is RenderOffstage && parent.offstage) return false;
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null &&
          !clip.overlaps(
            MatrixUtils.transformRect(
              box.getTransformTo(parent),
              box.paintBounds,
            ),
          )) {
        return false;
      }
      child = parent;
    }
    if (child is RenderView) {
      return (Offset.zero & child.size).overlaps(
        MatrixUtils.transformRect(box.getTransformTo(child), box.paintBounds),
      );
    }
    return true;
  }

  @override
  void dispose() {
    _unlisten();
    if (_visible) widget.onChanged(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _VisibilityPaint(onPaint: _queueCheck, child: widget.child);
}

class _VisibilityPaint extends SingleChildRenderObjectWidget {
  const _VisibilityPaint({required this.onPaint, required super.child});

  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderVisibilityPaint(onPaint);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderVisibilityPaint renderObject,
  ) => renderObject.onPaint = onPaint;
}

class _RenderVisibilityPaint extends RenderProxyBox {
  _RenderVisibilityPaint(this.onPaint);

  VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPaint();
  }
}
