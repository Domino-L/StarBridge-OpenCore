import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../shared/visible_surface.dart';
import 'community_visible_refresh.dart';
import 'community_workspace_controller.dart';

/// A transient failure (relay restarting, 502) re-reads by itself while the
/// workspace is shown: 3 s, 6 s, 12 s, 24 s, then every 30 s (user request
/// 2026-10-23). A hidden page waits for its return.
final class CommunityReadRecovery {
  CommunityReadRecovery(this._wanted, this._retry);
  static const _seconds = [3, 6, 12, 24, 30];
  final bool Function() _wanted;
  final void Function() _retry;
  Timer? _timer;
  int _attempt = 0;
  bool _hidden = false;

  set hidden(bool value) {
    if (_hidden == value) return;
    _hidden = value;
    value ? cancel() : schedule();
  }

  void schedule() {
    cancel();
    if (_hidden || !_wanted()) return;
    final seconds = _seconds[_attempt.clamp(0, _seconds.length - 1)];
    _attempt++;
    _timer = Timer(Duration(seconds: seconds), () {
      _timer = null;
      if (_wanted()) _retry();
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void succeeded() => _attempt = 0;
}

/// Tells the workspace whether a page shows it, so a hidden one starts nothing.
mixin CommunityWorkspaceVisibility<T extends StatefulWidget>
    on State<T>, VisibleSurface<T>, CommunityVisibleRefresh<T> {
  CommunityWorkspaceController? _presented;

  void presentWorkspace(CommunityWorkspaceController? model) {
    _presented?.setViewVisible(this, false);
    _presented = model?..setViewVisible(this, isCommunityVisible);
  }

  @override
  void communityVisibilityChanged(bool visible, bool initial) =>
      _presented?.setViewVisible(this, visible);
}
