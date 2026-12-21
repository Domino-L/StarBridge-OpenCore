import 'package:flutter/widgets.dart';

import '../communities/community_visible_refresh.dart';
import 'official_fleet_models.dart';
import 'official_fleet_members_module.dart';
import 'official_fleet_workspace.dart';

bool officialFleetMembersRuntimeVisible(
  OfficialFleetWorkspaceSection section, {required bool surfaceVisible}
) => surfaceVisible && (section == OfficialFleetWorkspaceSection.members ||
    section == OfficialFleetWorkspaceSection.channel);

/// Member rows and the channel online sidebar share the runtime worker.
mixin OfficialFleetMembersVisibility
    on
        State<OfficialFleetWorkspace>,
        CommunityVisibleRefresh<OfficialFleetWorkspace> {
  bool? _membersVisible;

  void _syncMembersVisibility() {
    final visible = officialFleetMembersRuntimeVisible(widget.section,
        surfaceVisible: surfaceVisible);
    if (_membersVisible == visible) return;
    _membersVisible = visible;
    widget.module.members.setRuntimeActivityVisible(visible);
    setOfficialFleetMembersRetryVisible(widget.module.members, visible);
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
      setOfficialFleetMembersRetryVisible(oldWidget.module.members, false);
      _membersVisible = null;
    }
    _syncMembersVisibility();
  }

  @override
  void dispose() {
    widget.module.members.setRuntimeActivityVisible(false);
    setOfficialFleetMembersRetryVisible(widget.module.members, false);
    super.dispose();
  }
}
