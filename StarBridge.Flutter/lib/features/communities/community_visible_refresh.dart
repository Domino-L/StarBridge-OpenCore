import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../shared/visible_surface.dart';
import '../../shared/diagnostics/loading_read_scope.dart';

/// Hidden surfaces defer events until the next visible catch-up read.
mixin CommunityVisibleRefresh<T extends StatefulWidget>
    on State<T>, VisibleSurface<T> {
  Timer? _visibleRefresh, _eventRefresh;
  StreamSubscription<void>? _changes;
  Stream<void>? _source;
  Stream<void>? get communityChanges => null;
  bool get communityEventsHealthy => false;
  bool _eventPending = false;
  SurfaceElapsed? _hiddenFor;
  bool get communityCatchUpOnShow => true;
  bool get communityCatchUpAfterInterval => true;
  late final VoidCallback _passiveRefresh;
  int _visibilityEpoch = 0;
  Future<void> refreshVisibleCommunity();
  Duration get communityRefreshInterval => const Duration(seconds: 15);
  bool get isCommunityVisible => surfaceVisible;

  @override
  void initState() {
    super.initState();
    // Lifecycle dispatch can run outside the registration's diagnostics zone.
    _passiveRefresh = backgroundLoadingCallback(() {
      _eventPending = false;
      unawaited(refreshVisibleCommunity());
    });
  }

  @override
  void surfaceVisibilityChanged(bool visible, bool initial) {
    final epoch = ++_visibilityEpoch;
    _visibleRefresh?.cancel();
    _visibleRefresh = null;
    _eventRefresh?.cancel();
    _eventRefresh = null;
    communityVisibilityChanged(visible, initial);
    if (!visible) {
      _hiddenFor ??= SurfaceElapsed();
      return;
    }
    final missedInterval =
        (_hiddenFor?.elapsed ?? Duration.zero) >= communityRefreshInterval;
    _hiddenFor = null;
    if (!initial &&
        (_eventPending ||
            communityCatchUpOnShow &&
                (surfaceResuming ||
                    communityCatchUpAfterInterval && missedInterval))) {
      scheduleMicrotask(() {
        if (mounted && epoch == _visibilityEpoch) refreshCommunityIfVisible();
      });
    }
    _visibleRefresh = Timer.periodic(communityRefreshInterval, (_) {
      if (!communityEventsHealthy || _eventPending) refreshCommunityIfVisible();
    });
  }

  void communityVisibilityChanged(bool visible, bool initial) {}

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listenToChanges();
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    _listenToChanges();
  }

  void _listenToChanges() {
    final source = communityChanges;
    // Controller streams are new wrappers per `.stream` call but compare equal;
    // resubscribing on every rebuild would drop an event seen while hidden.
    if (source == _source) return;
    unawaited(_changes?.cancel());
    _source = source;
    _eventPending = false;
    _changes = source?.listen((_) {
      _eventPending = true;
      _queueEvent();
    });
  }

  void _queueEvent() {
    if (!isCommunityVisible || _eventRefresh?.isActive == true) return;
    _eventRefresh = Timer(
      const Duration(milliseconds: 120),
      refreshCommunityIfVisible,
    );
  }

  void refreshCommunityIfVisible() {
    if (!isCommunityVisible) {
      _eventPending = true;
      return;
    }
    _passiveRefresh();
  }

  @override
  void dispose() {
    _visibleRefresh?.cancel();
    _eventRefresh?.cancel();
    unawaited(_changes?.cancel());
    super.dispose();
  }
}
