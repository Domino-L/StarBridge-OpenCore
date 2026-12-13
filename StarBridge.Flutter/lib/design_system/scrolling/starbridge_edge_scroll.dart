import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'starbridge_scroll_behavior.dart';

/// Lets a container hand its end padding to the scroll views inside it, so
/// their scrollbars sit on the container's end edge instead of inside the
/// padding (user 11-27: "很多地方的滚动条都太靠左了，会挡东西").
///
/// The container drops its own end padding and wraps its body in this scope
/// with the padding it used to have as [end]. Scroll views take
/// [StarBridgeEdgeScroll.padding]; other children wrap in
/// [StarBridgeEdgeScroll.inset], so everything keeps its old alignment.
class StarBridgeEdgeScroll extends InheritedWidget {
  const StarBridgeEdgeScroll({
    required this.end,
    required super.child,
    super.key,
  });

  /// The end padding the container used to have.
  final double end;

  /// Material's [AlertDialog] content padding, minus the end side, for a
  /// dialog whose content is wrapped in a scope with [dialogEnd].
  static const dialogContentPadding = EdgeInsetsDirectional.fromSTEB(
    24,
    16,
    0,
    24,
  );
  static const dialogEnd = 24.0;

  static double endOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StarBridgeEdgeScroll>()?.end ??
      0;

  /// Padding for a vertical scroll view in this scope: what is left of the
  /// container's end padding after the scrollbar lane.
  static EdgeInsetsDirectional padding(
    BuildContext context, {
    double top = 0,
    double bottom = 0,
  }) => EdgeInsetsDirectional.only(
    top: top,
    bottom: bottom,
    end: math.max(0, endOf(context) - laneOf(context)),
  );

  /// The lane [StarBridgeScrollBehavior] keeps for the scrollbar here: only
  /// desktop platforms get scrollbars.
  static double laneOf(BuildContext context) =>
      switch (ScrollConfiguration.of(context).getPlatform(context)) {
        TargetPlatform.windows ||
        TargetPlatform.macOS ||
        TargetPlatform.linux => starBridgeScrollbarGutter(context),
        _ => 0,
      };

  /// A non-scrolling child that keeps the container's old end padding.
  static Widget inset({required Widget child}) => Builder(
    builder: (context) => Padding(
      padding: EdgeInsetsDirectional.only(end: endOf(context)),
      child: child,
    ),
  );

  /// Column children: everything but the [Flexible] scroll area keeps the
  /// container's old end padding.
  static List<Widget> insetChildren(List<Widget> children) => [
    for (final child in children)
      child is Flexible ? child : inset(child: child),
  ];

  @override
  bool updateShouldNotify(StarBridgeEdgeScroll oldWidget) =>
      end != oldWidget.end;
}
