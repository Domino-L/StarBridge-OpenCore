import 'dart:async';

import 'package:flutter/material.dart';

import 'community_disband_port.dart';
import 'community_ownership_exit_port.dart';
import 'community_settings_workspace.dart';
import 'community_workspace_controller.dart';
import 'community_workspace_port.dart';

import 'community_workspace_management_chrome.dart';

Widget _managementFrame(
  BuildContext context,
  String name,
  Future<void> Function() back,
  Future<void> Function() refresh,
  Widget progress,
  Widget management,
) => Column(
  key: const Key('community-internal-workspace'),
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    communityWorkspaceManagementHeader(
      context,
      name: name,
      onBack: back,
      onRefresh: refresh,
    ),
    const Divider(height: 24),
    progress,
    Expanded(child: management),
  ],
);

Widget communityWorkspaceManagement(
  BuildContext context, {
  required Widget members,
  required CommunityWorkspacePort port,
  required CommunityWorkspace workspace,
  required CommunityWorkspaceController model,
  required GlobalKey<CommunitySettingsWorkspaceState> settingsKey,
  CommunitySettingsRequest? requestedTab,
  required Stream<void> contextInvalidations,
  required void Function(String, String)? onNameConfirmed,
  required bool busy,
  required Future<void> Function() onMembers,
  required Future<void> Function() onRefresh,
  required Widget progress,
  required Future<void> Function() onOwnershipExit,
  required Future<void> Function() onDisband,
}) {
  final owner = workspace.access['isOwner'] == true;
  final showOwnershipExit =
      owner &&
      port is CommunityOwnershipExitPort &&
      (port as CommunityOwnershipExitPort).ownershipExitAvailable;
  final showDisband =
      owner &&
      port is CommunityDisbandPort &&
      (port as CommunityDisbandPort).disbandAvailable;
  final management = CommunitySettingsWorkspace(
    key: settingsKey,
    members: members,
    requestedTab: requestedTab,
    port: port,
    workspace: workspace,
    targetRef: model.targetRef,
    images: model.image,
    logoLoading: model.imageLoading('logo'),
    logoFailed: model.imageFailed('logo'),
    contextInvalidations: contextInvalidations,
    onMembers: onMembers,
    onNameConfirmed: onNameConfirmed,
    onWorkspaceChanged: (images) =>
        unawaited(model.load(refreshImages: images)),
    hasDangerActions: showOwnershipExit || showDisband,
    dangerActions: communityWorkspaceDangerActions(
      context,
      showOwnershipExit: showOwnershipExit,
      showDisband: showDisband,
      busy: busy,
      onOwnershipExit: onOwnershipExit,
      onDisband: onDisband,
    ),
  );
  return _managementFrame(
    context,
    workspace.name,
    onMembers,
    onRefresh,
    progress,
    management,
  );
}
