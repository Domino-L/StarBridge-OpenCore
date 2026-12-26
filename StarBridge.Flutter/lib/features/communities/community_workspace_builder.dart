import 'package:flutter/material.dart';

import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import 'communities_module.dart';
import 'community_workspace_port.dart';
import 'community_workspace_view.dart';

Widget buildCommunityWorkspace({
  required CommunitiesModule model,
  required CommunityCard selected,
  required bool holo,
  required GlobalKey<CommunityWorkspaceViewState> workspaceKey,
  required Future<void> Function(CommunityCard, String) act,
  required String Function(String) t,
}) {
  return CommunityWorkspaceView(
    holo: holo,
    key: workspaceKey,
    port: model.port as CommunityWorkspacePort,
    targetRef: selected.targetRef,
    organizationKey: selected.key,
    logo: selected.logo,
    activityOpen: model.activityDestination?.$1 == selected.key
        ? model.activityDestination?.$2
        : null,
    consumeActivityDestination: model.consumeActivityDestination,
    opening: model.activityDestination?.$1 == selected.key
        ? model.activityDestination?.$3
        : null,
    session: model.workspaceSession,
    onFocused: model.onWorkspaceFocused,
    onGovernanceChanged: model.refreshCurrentMembership,
    onNameConfirmed: (code, name) =>
        model.applyOrganizationName(selected.key, code, name),
    actions: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final action in selected.actions)
          StarBridgeActionButton(
            controlKey: ValueKey('community-workspace-command-$action'),
            tone: action == 'leave' ? ActionTone.warning : null,
            onActivate: !model.canExecute(selected)
                ? null
                : (_) => act(selected, action),
            child: Text(t('action.$action')),
          ),
      ],
    ),
  );
}
