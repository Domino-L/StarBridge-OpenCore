import 'package:flutter/material.dart';

import 'panel_dialog_scope.dart';
import 'starbridge_dialog.dart';

/// The dialogs opened from inside one [StarBridgeDialogScope], including the
/// ones opened from those dialogs.
class StarBridgeDialogRoutes {
  final _routes = <ModalRoute<dynamic>>[];

  void add(ModalRoute<dynamic> route) {
    _routes
      ..removeWhere((known) => known.navigator == null)
      ..add(route);
  }

  /// Closes them without a result, innermost first. Dialogs that another
  /// feature opened on top are not known here and stay.
  void retire() {
    for (final route in _routes.reversed.toList()) {
      if (route is StarBridgeDialogRoute) {
        retireStarBridgeDialog(route);
      } else if (route.isActive) {
        route.navigator?.removeRoute(route);
      }
    }
    _routes.clear();
  }
}

/// Lets a page close every dialog it owns when the page itself goes away.
class StarBridgeDialogScope extends InheritedWidget {
  const StarBridgeDialogScope({
    required this.routes,
    required super.child,
    super.key,
  });
  final StarBridgeDialogRoutes routes;

  static StarBridgeDialogRoutes? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<StarBridgeDialogScope>()?.routes;

  @override
  bool updateShouldNotify(StarBridgeDialogScope oldWidget) => false;
}

/// Flutter's [showDialog] for a page inside a [StarBridgeDialogScope]: the
/// dialog, and what is opened from it, closes together with the page.
Future<T?> showOwnedDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = true,
  bool barrierDismissible = true,
}) {
  final root = useRootNavigator && PanelDialogScope.allowsRoot(context);
  final owned = StarBridgeDialogScope.of(context);
  if (owned == null) {
    return showDialog<T>(
      context: context,
      useRootNavigator: root,
      barrierDismissible: barrierDismissible,
      builder: builder,
    );
  }
  final navigator = Navigator.of(context, rootNavigator: root);
  final route = DialogRoute<T>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierColor:
        DialogTheme.of(context).barrierColor ??
        Theme.of(context).dialogTheme.barrierColor ??
        Colors.black54,
    barrierDismissible: barrierDismissible,
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    builder: (_) => StarBridgeDialogScope(
      routes: owned,
      child: Builder(builder: builder),
    ),
  );
  owned.add(route);
  return navigator.push(route);
}
