import 'package:flutter/material.dart';

/// Defines the left edge of the content region for [child]'s readouts.
class StarBridgeSnackBarContentRegion extends InheritedWidget {
  const StarBridgeSnackBarContentRegion({
    required this.leftInset,
    required Scaffold child,
    super.key,
  }) : super(child: child);

  final double leftInset;

  static double leftInsetOf(BuildContext context) {
    final region = context
        .dependOnInheritedWidgetOfExactType<StarBridgeSnackBarContentRegion>();
    // A nested Scaffold with a messenger of its own keeps its own alignment.
    return region != null &&
            identical(Scaffold.maybeOf(context)?.widget, region.child)
        ? region.leftInset
        : 0;
  }

  @override
  bool updateShouldNotify(StarBridgeSnackBarContentRegion oldWidget) =>
      leftInset != oldWidget.leftInset;
}
