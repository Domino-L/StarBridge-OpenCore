import 'package:flutter/widgets.dart';

/// How wide the sidebar is when open at this window width, for panels in it
/// that keep their open layout while it is collapsed (12-05 图标零偏移: a
/// hidden caption keeps the height it has open, so rows below do not move).
class NavigationOpenWidth extends InheritedWidget {
  const NavigationOpenWidth({
    required this.width,
    required super.child,
    super.key,
  });

  final double width;

  static double? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NavigationOpenWidth>()?.width;

  @override
  bool updateShouldNotify(NavigationOpenWidth oldWidget) =>
      width != oldWidget.width;
}
