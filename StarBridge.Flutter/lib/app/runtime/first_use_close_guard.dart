import 'package:flutter/widgets.dart';

/// Only a mounted product setup route can opt into handling WM_CLOSE.
/// A dialog above it or a different route with the same name must still block.
final class FirstUseCloseGuard {
  final _handlers = Expando<Future<bool> Function()>();

  VoidCallback register(Route<dynamic> route, Future<bool> Function() close) {
    _handlers[route] = close;
    return () {
      if (_handlers[route] == close) _handlers[route] = null;
    };
  }

  Future<bool> close(Route<dynamic>? route) async {
    if (route == null || !route.isCurrent) return false;
    final handler = _handlers[route];
    return handler != null && await handler();
  }
}
