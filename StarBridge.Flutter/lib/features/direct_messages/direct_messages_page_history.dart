import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/user_avatar_menu.dart';
import '../common/social_identity_text.dart';
import '../communities/community_invitation_send_copy.dart';
import 'direct_message_conversation_tag.dart';
import 'chat_avatar.dart';
import 'direct_message_history_list.dart';
import 'direct_message_composer.dart';
import 'direct_messages_module.dart';
import 'direct_message_directory.dart';
import 'chat_connection_notice.dart';
import 'direct_message_reply.dart';

Widget buildDirectMessageHistory(
  BuildContext context, {
  required bool narrow,
  required DirectMessagesModule module,
  required Conversation target,
  required ScrollController scroll,
  required Map<String, GlobalKey> messageKeys,
  required ChatConnectionNotice connection,
  required DirectMessageReplyState reply,
  required bool openingInvite,
  required String Function(String) t,
  required String Function(DateTime) time,
  required Future<bool> Function() leaveDraft,
  required Future<void> Function() send,
  required VoidCallback? openProfile,
  required Future<void> Function(String)? openInvitation,
  required Future<void> Function()? sendInvitation,
}) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (narrow)
              StarBridgeIconAction(
                controlKey: const ValueKey('chat-back-list'),
                label: t('backList'),
                onActivate: (source) => unawaited(
                  runStarBridgeActivation<void>(source, () async {
                    if (await leaveDraft()) module.back();
                  }),
                ),
                icon: const StandardIcon(
                  StandardIconSemantic.arrowBack,
                  size: 18,
                ),
              ),
            ChatAvatar(
              onViewProfile: openProfile,
              label: target.name,
              listPresenceKey: switch (conversationPresence(
                target.state,
                target.presence,
              )) {
                final presence? => 'presence.$presence',
                _ => null,
              },
              source: target.avatar,
              size: 30,
              target: UserTarget(
                'conversation',
                target.ref,
                query: target.gameId,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // D554/D565: the name opens the same profile as the
                  // avatar beside it.
                  UserAvatarMenu(
                    key: const ValueKey('direct-header-name-link'),
                    name: target.name,
                    listPresenceKey: switch (conversationPresence(
                      target.state,
                      target.presence,
                    )) {
                      final presence? => 'presence.$presence',
                      _ => null,
                    },
                    onViewProfile: openProfile,
                    target: UserTarget(
                      'conversation',
                      target.ref,
                      query: target.gameId,
                    ),
                    child: SocialIdentityText(
                      callsign: target.name,
                      gameId: target.gameId,
                      callsignStyle: Theme.of(context).textTheme.titleMedium,
                      gameIdColor: context.tokens.colors.textSecondary,
                    ),
                  ),
                  if (conversationPresence(target.state, target.presence)
                      case final presence?)
                    directMessagePresenceLabel(
                      context,
                      presence,
                      lastOnlineDays: target.lastOnlineDays,
                    )
                  else if (target.state == 'friend' &&
                      target.lastOnlineDays != null)
                    directMessageLastOnlineLabel(
                      context,
                      target.lastOnlineDays!,
                    ),
                  if (directConversationTag(module.state) case final tag?)
                    Text(t(tag), style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            StarBridgeIconAction(
              controlKey: const ValueKey('chat-refresh-history'),
              label: t(module.hasNewer ? 'moreNew' : 'refreshMessages'),
              onActivate: module.busy || module.authorizationExpired
                  ? null
                  : (_) => module.load(newer: true),
              icon: const StandardIcon(StandardIconSemantic.refresh, size: 18),
            ),
            StarBridgeIconAction(
              controlKey: const ValueKey('chat-latest'),
              label: t('latest'),
              onActivate: module.busy || module.authorizationExpired
                  ? null
                  : (_) {
                      if (scroll.hasClients) scroll.jumpTo(0);
                      unawaited(module.load());
                    },
              icon: const StandardIcon(
                StandardIconSemantic.arrowDownward,
                size: 18,
              ),
            ),
          ],
        ),
        if (!const {'friend', 'accepted', 'trade'}.contains(module.state))
          Text(
            t('state.${module.state}'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (!module.supportsSending)
          Text(t('readOnly'), style: Theme.of(context).textTheme.bodySmall),
        if (module.error == null && module.historySyncError != null)
          Semantics(
            key: const ValueKey('chat-history-sync-failed'),
            liveRegion: true,
            child: Text(
              t(
                module.historySyncError == 'limit'
                    ? 'error.limit'
                    : 'historySyncFailed',
              ),
              style: TextStyle(color: context.tokens.colors.warning),
            ),
          ),
        const Divider(height: 16),
        ChatReconnectLine(connection),
        Expanded(
          child: DirectMessageHistoryList(
            module: module,
            target: target,
            scroll: scroll,
            messageKeys: messageKeys,
            time: time,
            openProfile: openProfile,
            body: (message) => DirectMessageBody(
              message: message,
              peer: target.name,
              openingInvite: openingInvite,
              onOpenInvitation: openInvitation == null
                  ? null
                  : (code) => unawaited(openInvitation(code)),
              onReply:
                  reply.available &&
                      (!module.supportsTradeContext ||
                          module.canSend ||
                          message.tradeContext != null)
                  ? () => reply.start(message)
                  : null,
              onOpenReply: reply.openFor(context, message, messageKeys),
              highlighted: reply.highlighted == message.id,
              onViewProfile: openProfile,
            ),
          ),
        ),
        DirectMessageComposer(
          module,
          reply: DirectMessageReplyStrip(reply, peer: target.name),
          onSend: () => unawaited(send()),
          connection: connection,
        ),
        if (sendInvitation != null)
          Align(
            alignment: Alignment.centerLeft,
            child: StarBridgeActionButton(
              controlKey: const ValueKey('chat-send-organization-invitation'),
              kind: StarBridgeActionKind.quiet,
              onActivate: openingInvite || !module.canSend || module.busy
                  ? null
                  : (source) => unawaited(
                      runStarBridgeActivation<void>(source, sendInvitation),
                    ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const StandardIcon(StandardIconSemantic.groupAdd),
                  const SizedBox(width: 8),
                  Text(invitationSendText(context, 'sendTitle')),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
