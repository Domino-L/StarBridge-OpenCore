import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Stacked activity rows for the narrow layout (D204).
///
/// Rows before [optionalFrom] carry real content (rally, announcements, polls
/// with data): they take whatever height they need and the surrounding scroll
/// view reaches all of them. Rows from [optionalFrom] on are "coming soon"
/// fillers: each one is shown only when it fits whole inside [viewport];
/// otherwise it and every later filler are left out, never drawn half cut,
/// never hit, read out or focused.
class ActivityStackedRows extends StatefulWidget {
  const ActivityStackedRows({
    required this.optionalFrom,
    required this.viewport,
    required this.gap,
    required this.children,
    super.key,
  });

  final int optionalFrom;
  final double viewport, gap;
  final List<Widget> children;

  @override
  State<ActivityStackedRows> createState() => _StackedRowsState();
}

class _StackedRowsState extends State<ActivityStackedRows> {
  Set<int> _hidden = const {};

  void _report(Set<int> hidden) {
    if (setEquals(hidden, _hidden)) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && !setEquals(hidden, _hidden)) {
        setState(() => _hidden = hidden);
      }
    });
  }

  @override
  Widget build(BuildContext context) => _Rows(
    optionalFrom: widget.optionalFrom,
    viewport: widget.viewport,
    gap: widget.gap,
    onHidden: _report,
    children: [
      for (final (i, child) in widget.children.indexed)
        ExcludeFocus(excluding: _hidden.contains(i), child: child),
    ],
  );
}

class _Rows extends MultiChildRenderObjectWidget {
  const _Rows({
    required this.optionalFrom,
    required this.viewport,
    required this.gap,
    required this.onHidden,
    required super.children,
  });

  final int optionalFrom;
  final double viewport, gap;
  final ValueChanged<Set<int>> onHidden;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderActivityStackedRows(optionalFrom, viewport, gap, onHidden);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderActivityStackedRows renderObject,
  ) => renderObject
    ..optionalFrom = optionalFrom
    ..viewport = viewport
    ..gap = gap
    ..onHidden = onHidden;
}

class _RowData extends ContainerBoxParentData<RenderBox> {
  bool shown = true;
}

class RenderActivityStackedRows extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _RowData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _RowData> {
  RenderActivityStackedRows(
    this._optionalFrom,
    this._viewport,
    this._gap,
    this.onHidden,
  );

  int _optionalFrom;
  double _viewport, _gap;
  ValueChanged<Set<int>> onHidden;

  set optionalFrom(int value) {
    if (value == _optionalFrom) return;
    _optionalFrom = value;
    markNeedsLayout();
  }

  set viewport(double value) {
    if (value == _viewport) return;
    _viewport = value;
    markNeedsLayout();
  }

  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _RowData) child.parentData = _RowData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final hidden = <int>{};
    var y = 0.0;
    var index = 0;
    var dropped = false;
    var changed = false;
    for (var child = firstChild; child != null; index++) {
      final data = child.parentData! as _RowData;
      final optional = index >= _optionalFrom;
      // Real rows are never capped: the scroll view shows them in full.
      child.layout(
        BoxConstraints(
          minWidth: width,
          maxWidth: width,
          maxHeight: optional ? _viewport : double.infinity,
        ),
        parentUsesSize: true,
      );
      final top = y + _gap;
      dropped =
          dropped || (optional && top + child.size.height > _viewport + .5);
      final shown = !(optional && dropped);
      changed = changed || shown != data.shown;
      data.shown = shown;
      if (shown) {
        data.offset = Offset(0, top);
        y = top + child.size.height;
      } else {
        data.offset = Offset.zero;
        hidden.add(index);
      }
      child = data.nextSibling;
    }
    size = constraints.constrain(Size(width, y));
    if (changed) markNeedsSemanticsUpdate();
    onHidden(hidden);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (var child = firstChild; child != null;) {
      final data = child.parentData! as _RowData;
      if (data.shown) context.paintChild(child, offset + data.offset);
      child = data.nextSibling;
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (var child = lastChild; child != null;) {
      final data = child.parentData! as _RowData;
      if (data.shown &&
          result.addWithPaintOffset(
            offset: data.offset,
            position: position,
            hitTest: (result, transformed) =>
                child!.hitTest(result, position: transformed),
          )) {
        return true;
      }
      child = data.previousSibling;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    for (var child = firstChild; child != null;) {
      final data = child.parentData! as _RowData;
      if (data.shown) visitor(child);
      child = data.nextSibling;
    }
  }

  // Only ever placed inside a scroll view; nothing asks for intrinsic sizes.
  @override
  double computeMinIntrinsicHeight(double width) => 0;
  @override
  double computeMaxIntrinsicHeight(double width) => 0;
  @override
  double computeMinIntrinsicWidth(double height) => 0;
  @override
  double computeMaxIntrinsicWidth(double height) => 0;
}
