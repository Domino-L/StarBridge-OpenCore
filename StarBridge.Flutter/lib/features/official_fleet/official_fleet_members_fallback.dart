import '../../shared/relay_services.dart';

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../communities/community_visible_refresh.dart';

/// Five-minute reconciliation exists only while the workspace is visible.
mixin OfficialFleetMembersFallback<T extends StatefulWidget>
    on CommunityVisibleRefresh<T> {
  Future<void> refreshMembers();
  Timer? _membersFallback;
  @override
  void communityVisibilityChanged(bool visible, bool initial) {
    super.communityVisibilityChanged(visible, initial);
    _membersFallback?.cancel();
    _membersFallback = null;
    if (!visible) return;
    // Resume starts a fresh fallback interval. Identity refresh already owns
    // member reconciliation on app resume; do not add a second roster read.
    _membersFallback = Timer.periodic(const Duration(minutes: 5), (_) {
      if (!RelayService.officialFleet.blocked) unawaited(refreshMembers());
    });
  }

  @override
  void dispose() {
    _membersFallback?.cancel();
    super.dispose();
  }
}
