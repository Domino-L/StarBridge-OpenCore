import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../design_system/interaction/starbridge_action_button.dart';

/// The height the activity stage can show without scrolling. The layout
/// provides it around the scrolling stage; null when the stage is not
/// inside the activity layout (tests, previews).
class ActivityStageViewport extends InheritedWidget {
  const ActivityStageViewport({
    super.key,
    required this.height,
    required super.child,
  });

  final double height;

  static double? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ActivityStageViewport>()
      ?.height;

  @override
  bool updateShouldNotify(ActivityStageViewport old) => old.height != height;
}

/// The announcement stage column: [before] the body, the body, then [after]
/// (feedback, history, rally, actions). Inside a known viewport the column
/// is capped to it and the body takes only the height the other children
/// leave, so a rally or an action is never pushed below the fold; the body
/// shows whole when it fits, otherwise as many lines as fit with "show full
/// text". Expanded, or without a viewport, the body shows whole and the
/// stage scrolls.
class ActivityAnnouncementColumn extends StatefulWidget {
  const ActivityAnnouncementColumn({
    super.key,
    required this.before,
    required this.text,
    required this.style,
    required this.after,
    required this.expandLabel,
    required this.collapseLabel,
    this.spacing = 0,
  });

  final List<Widget> before, after;
  final String text;
  final TextStyle style;
  final String expandLabel, collapseLabel;
  final double spacing;

  @override
  State<ActivityAnnouncementColumn> createState() =>
      _ActivityAnnouncementColumnState();
}

class _ActivityAnnouncementColumnState
    extends State<ActivityAnnouncementColumn> {
  bool _expanded = false;

  @override
  void didUpdateWidget(ActivityAnnouncementColumn old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _expanded = false;
  }

  void _toggle() => setState(() => _expanded = !_expanded);

  @override
  Widget build(BuildContext context) {
    final viewport = ActivityStageViewport.maybeOf(context);
    final fitted = viewport != null && !_expanded;
    final body = _expanded
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _text(null),
              _ToggleButton(label: widget.collapseLabel, onPressed: _toggle),
            ],
          )
        : fitted
        ? _FittedBody(
            text: widget.text,
            style: widget.style,
            textFor: _text,
            toggle: _ToggleButton(
              label: widget.expandLabel,
              onPressed: _toggle,
            ),
          )
        : _text(null);
    if (fitted) {
      return _FitColumn(
        viewport: viewport,
        minBody: _minBody(context),
        spacing: widget.spacing,
        children: [_part(widget.before), body, _part(widget.after)],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: widget.spacing,
      children: [...widget.before, body, ...widget.after],
    );
  }

  Widget _part(List<Widget> children) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: widget.spacing,
    children: children,
  );

  /// One body line plus the toggle: the least the fitted body is given, so
  /// it never overflows; when the rest of the stage leaves less, the stage
  /// scrolls instead.
  double _minBody(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: widget.text,
        style: DefaultTextStyle.of(context).style.merge(widget.style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final line = painter.height;
    painter.dispose();
    return line + _ToggleButton.heightOf(context, widget.expandLabel);
  }

  Widget _text(int? lines) => Text(
    widget.text,
    key: const Key('activity-announcement-body'),
    maxLines: lines,
    overflow: lines == null ? null : TextOverflow.ellipsis,
    style: widget.style,
  );
}

class _ToggleButton extends StatelessWidget {
  const _ToggleButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  static const minimumHeight = 32.0;

  /// The label style the button renders with: the text button theme's,
  /// else labelLarge. The button is given this same style, so the measured
  /// and the drawn height agree.
  static TextStyle labelStyle(BuildContext context) =>
      TextButtonTheme.of(context).style?.textStyle?.resolve(const {}) ??
      Theme.of(context).textTheme.labelLarge ??
      const TextStyle();

  /// The button's real height at the current text size.
  static double heightOf(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(labelStyle(context)),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height > minimumHeight ? height : minimumHeight;
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: StarBridgeActionButton(
      controlKey: const Key('activity-announcement-body-toggle'),
      kind: StarBridgeActionKind.quiet,
      onActivate: (_) => onPressed(),
      // Same geometry in every suite, so the measured height holds.
      padding: EdgeInsets.zero,
      minHeight: minimumHeight,
      nativeStyle: ButtonStyle(
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        textStyle: WidgetStatePropertyAll(labelStyle(context)),
        minimumSize: const WidgetStatePropertyAll(Size(0, minimumHeight)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label),
    ),
  );
}

/// The body inside the height the column leaves for it.
class _FittedBody extends StatelessWidget {
  const _FittedBody({
    required this.text,
    required this.style,
    required this.textFor,
    required this.toggle,
  });

  final String text;
  final TextStyle style;
  final Widget Function(int? lines) textFor;
  final _ToggleButton toggle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (!box.hasBoundedHeight || !box.hasBoundedWidth) return textFor(null);
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: box.maxWidth);
      final needed = painter.height;
      final metrics = painter.computeLineMetrics();
      painter.dispose();
      if (needed <= box.maxHeight || metrics.isEmpty) return textFor(null);
      final line = needed / metrics.length;
      final room =
          box.maxHeight - _ToggleButton.heightOf(context, toggle.label);
      final fit = (room / line).floor();
      // The other children keep their place; the body yields down to one
      // line beside the toggle.
      final lines = fit < 1 ? 1 : fit;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [textFor(lines), toggle],
      );
    },
  );
}

/// [before, body, after]: before and after take their natural height; the
/// body gets what is left of [viewport], but never less than [minBody].
class _FitColumn extends MultiChildRenderObjectWidget {
  const _FitColumn({
    required this.viewport,
    required this.minBody,
    required this.spacing,
    required super.children,
  });

  final double viewport, minBody, spacing;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFitColumn(viewport, minBody, spacing);

  @override
  void updateRenderObject(BuildContext context, _RenderFitColumn render) =>
      render
        ..viewport = viewport
        ..minBody = minBody
        ..spacing = spacing;
}

class _FitParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderFitColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FitParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FitParentData> {
  _RenderFitColumn(this._viewport, this._minBody, this._spacing);

  double _viewport, _minBody, _spacing;

  set viewport(double value) {
    if (value == _viewport) return;
    _viewport = value;
    markNeedsLayout();
  }

  set minBody(double value) {
    if (value == _minBody) return;
    _minBody = value;
    markNeedsLayout();
  }

  set spacing(double value) {
    if (value == _spacing) return;
    _spacing = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FitParentData) {
      child.parentData = _FitParentData();
    }
  }

  @override
  void performLayout() {
    final before = firstChild!;
    final body = childAfter(before)!;
    final after = childAfter(body)!;
    final loose = BoxConstraints(maxWidth: constraints.maxWidth);
    before.layout(loose, parentUsesSize: true);
    after.layout(loose, parentUsesSize: true);
    final gapBefore = before.size.height > 0 ? _spacing : 0.0;
    final gapAfter = after.size.height > 0 ? _spacing : 0.0;
    final room = math.max(
      _minBody,
      _viewport - before.size.height - after.size.height - gapBefore - gapAfter,
    );
    body.layout(loose.copyWith(maxHeight: room), parentUsesSize: true);
    var y = 0.0;
    var width = 0.0;
    for (final (child, gap) in [
      (before, gapBefore),
      (body, gapAfter),
      (after, 0.0),
    ]) {
      (child.parentData! as _FitParentData).offset = Offset(0, y);
      y += child.size.height + gap;
      width = math.max(width, child.size.width);
    }
    size = constraints.constrain(Size(width, y));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
