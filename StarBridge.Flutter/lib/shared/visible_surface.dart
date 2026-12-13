import 'package:flutter/widgets.dart';

import '../platform/window/native_viewport_visibility.dart';

/// Monotonic elapsed time, including frames advanced by a widget-test clock.
/// The stopwatch also covers real time when the hidden app produces no frames.
class SurfaceElapsed {
  final _watch = Stopwatch()..start();
  final _frame = WidgetsBinding.instance.currentSystemFrameTimeStamp;
  Duration get elapsed {
    final frames = WidgetsBinding.instance.currentSystemFrameTimeStamp - _frame;
    return frames > _watch.elapsed ? frames : _watch.elapsed;
  }
}

/// Owner visibility covers retained menu pages that have been switched away.
class VisibleSurfaceScope extends InheritedWidget {
  const VisibleSurfaceScope({
    required this.visible,
    required super.child,
    super.key,
  });
  final ValueNotifier<bool> visible;
  static ValueNotifier<bool>? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<VisibleSurfaceScope>()
      ?.visible;
  @override
  bool updateShouldNotify(VisibleSurfaceScope oldWidget) =>
      visible != oldWidget.visible;
}

/// Visibility notifications, with no polling or hidden timers.
mixin VisibleSurface<T extends StatefulWidget> on State<T> {
  AppLifecycleListener? _surfaceLifecycle;
  ValueNotifier<bool>? _ownerVisibility;
  bool _dependenciesVisible = false;
  bool _surfaceVisible = false;
  bool _observedVisibility = false;
  bool _resumePending = false;
  bool get surfaceResuming => _resumePending;
  bool get surfaceVisible => _surfaceVisible;
  void surfaceVisibilityChanged(bool visible, bool initial);

  @override
  void initState() {
    super.initState();
    _surfaceLifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) _resumePending = true;
        _syncSurfaceVisibility();
      },
    );
    nativeViewportMenus.addListener(_syncSurfaceVisibility);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner = VisibleSurfaceScope.of(context);
    if (!identical(owner, _ownerVisibility)) {
      _ownerVisibility?.removeListener(_syncSurfaceVisibility);
      _ownerVisibility = owner;
      owner?.addListener(_syncSurfaceVisibility);
    }
    _dependenciesVisible =
        TickerMode.valuesOf(context).enabled &&
        NativeViewportScope.isActive(context) &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    _syncSurfaceVisibility();
  }

  void _syncSurfaceVisibility() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final visible =
        mounted &&
        _dependenciesVisible &&
        (_ownerVisibility?.value ?? true) &&
        nativeViewportMenus.value == 0 &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    if (_observedVisibility && visible == _surfaceVisible) return;
    final initial = !_observedVisibility;
    _observedVisibility = true;
    _surfaceVisible = visible;
    surfaceVisibilityChanged(visible, initial);
    if (visible) _resumePending = false;
  }

  @override
  void dispose() {
    _ownerVisibility?.removeListener(_syncSurfaceVisibility);
    nativeViewportMenus.removeListener(_syncSurfaceVisibility);
    _surfaceLifecycle?.dispose();
    super.dispose();
  }
}
