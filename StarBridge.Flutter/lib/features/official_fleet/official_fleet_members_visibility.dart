import 'package:flutter/widgets.dart';

import '../communities/community_visible_refresh.dart';
import 'official_fleet_models.dart';
import 'official_fleet_workspace.dart';

/// The runtime worker follows the member surface, including retained routes.
mixin OfficialFleetMembersVisibility
    on
        State<OfficialFleetWorkspace>,
        CommunityVisibleRefresh<OfficialFleetWorkspace> {
  bool? _membersVisible;

  void _syncMembersVisibility() {
    final visible =
        surfaceVisible &&
        widget.section == OfficialFleetWorkspaceSection.members;
    if (_membersVisible == visible) return;
    _membersVisible = visible;
    widget.module.members.setRuntimeActivityVisible(visible);
  }

  @override
  void communityVisibilityChanged(bool visible, bool initial) {
    super.communityVisibilityChanged(visible, initial);
    _syncMembersVisibility();
  }

  @override
  void didUpdateWidget(covariant OfficialFleetWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.module.members, widget.module.members)) {
      oldWidget.module.members.setRuntimeActivityVisible(false);
      _membersVisible = null;
    }
    _syncMembersVisibility();
  }

  @override
  void dispose() {
    widget.module.members.setRuntimeActivityVisible(false);
    super.dispose();
  }
}
