import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../shared/visible_surface.dart';
import '../../shared/diagnostics/loading_read_scope.dart';
import 'community_announcements_controller.dart';

/// Matches the WPF announcement cadence without inventing a new transport:
/// visible time labels every two seconds, authorized readback every ten.
/// The entry and its modal share one controller; only the current route polls.
mixin CommunityAnnouncementsRefresh<T extends StatefulWidget>
    on State<T>, VisibleSurface<T> {
  CommunityAnnouncementsController get announcementModel;
  Timer? _announcementTimer;
  var _announcementTicks = 0;
  int _visibilityEpoch = 0;
  late final VoidCallback _passiveRead;

  @override
  void initState() {
    super.initState();
    _passiveRead = backgroundLoadingCallback(_refreshAnnouncements);
  }

  @override
  void surfaceVisibilityChanged(bool visible, bool initial) {
    final epoch = ++_visibilityEpoch;
    _announcementTimer?.cancel();
    _announcementTimer = null;
    _announcementTicks = 0;
    if (!visible) return;
    if (!initial) {
      scheduleMicrotask(() {
        if (!mounted ||
            epoch != _visibilityEpoch ||
            !surfaceVisible ||
            !announcementModel.active) {
          return;
        }
        announcementModel.refreshTimeLabels();
        _passiveRead();
      });
    }
    _announcementTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted || !surfaceVisible || !announcementModel.active) return;
      announcementModel.refreshTimeLabels();
      if (++_announcementTicks % 5 == 0) _passiveRead();
    });
  }

  void _refreshAnnouncements() {
    if (announcementModel.error == 'refreshRequired') return;
    unawaited(
      backgroundLoadingRead(() => announcementModel.refresh(background: true)),
    );
  }

  @override
  void dispose() {
    _announcementTimer?.cancel();
    super.dispose();
  }
}
