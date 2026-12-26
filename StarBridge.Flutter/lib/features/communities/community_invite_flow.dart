import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_dialog_owner.dart';

import 'communities_module.dart';
import 'community_invite_dialog.dart';
import 'community_invite_port.dart';
import 'example_communities.dart';

/// Shares the existing authoritative preview and confirmation flow.
Future<void> openCommunityInvitation(
  BuildContext context,
  CommunitiesModule module,
  String code,
) async {
  final port = module.port;
  if (port is! CommunityInvitePort) return;
  final revision = module.accountRevision;
  final example = port is ExampleCommunities;
  await showStarBridgeDialog<CommunityInviteOutcome>(
    context,
    barrierDismissible: false,
    builder: (_) => StarBridgeDialogOwnerGuard(
      isCurrent: () => context.mounted && revision == module.accountRevision,
      child: CommunityInviteDialog(
        port: port as CommunityInvitePort,
        initialCode: code,
        example: example,
      ),
    ),
  );
  if (!context.mounted || revision != module.accountRevision) return;
  await module.refreshJoined();
}
