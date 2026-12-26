import '../../shared/relay_service_banner.dart';
import '../../design_system/icons/standard_icon.dart';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'communities_module.dart';
import 'community_creation_port.dart';
import 'community_creation_copy.dart';
import 'community_invite_port.dart';
import 'community_invite_copy.dart';
import 'community_invitation_send_port.dart';
import 'community_invitation_send_copy.dart';

List<Widget> communityDirectoryHeader(
  BuildContext context,
  CommunitiesModule model,
  String Function(String) t, {
  required bool example,
  required bool creating,
  required bool inviting,
  required VoidCallback createOrganization,
  required VoidCallback enterInvite,
  required VoidCallback openOutbox,
}) => [
  Row(
    children: [
      Expanded(
        child: Text(
          t('discover'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
      ),
      StarBridgeActionButton(
        kind: StarBridgeActionKind.quiet,
        controlKey: const Key('community-directory-refresh'),
        onActivate: RelayService.organizations.blocked || model.busy
            ? null
            : (_) => model.refresh(),
        child: Text(t('refresh')),
      ),
      if (model.port is CommunityCreationPort)
        StarBridgeActionButton(
          kind: StarBridgeActionKind.primary,
          controlKey: const Key('community-create-open'),
          onActivate:
              RelayService.organizations.blocked || model.writing || creating
              ? null
              : (_) => createOrganization(),
          child: Text(creationText(context, 'title')),
        ),
    ],
  ),
  Text(
    t('subtitle'),
    style: TextStyle(color: context.tokens.colors.textSecondary),
  ),
  if (example)
    Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        t('example'),
        style: TextStyle(color: context.tokens.colors.warning),
      ),
    ),
  const SizedBox(height: 16),
  Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      if (model.port is CommunityInvitePort)
        StarBridgeActionButton(
          controlKey: const Key('community-admission-open'),
          onActivate:
              RelayService.organizations.blocked ||
                  model.writing ||
                  creating ||
                  inviting
              ? null
              : (_) => enterInvite(),
          child: Text(inviteText(context, 'title')),
        ),
      if (model.port is CommunityInvitationSendPort &&
          (model.port as CommunityInvitationSendPort)
              .invitationSendingAvailable)
        StarBridgeActionButton(
          controlKey: const Key('community-outbox-open'),
          onActivate: RelayService.organizations.blocked
              ? null
              : (_) => openOutbox(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const StandardIcon(StandardIconSemantic.outbox),
              const SizedBox(width: 8),
              Text(invitationSendText(context, 'records')),
            ],
          ),
        ),
    ],
  ),
  const SizedBox(height: 12),
];
