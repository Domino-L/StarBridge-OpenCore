import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../common/chat_bubble_skin_source.dart';
import '../common/chat_message_grouping.dart';
import '../common/chat_reply_widgets.dart';
import '../direct_messages/chat_message_bubble.dart';
import '../direct_messages/communication_time_formatter.dart';
import '../common/user_avatar_menu.dart';
import 'bridge_social_spaces.dart';
import 'lobby/space_avatar.dart';
import 'social_space_controls.dart';

String spaceSenderName(
  BuildContext context,
  SocialSpaceMessage message,
  Map<String, String?> names,
) => message.isSelf
    ? spaceText(context, 'you')
    : message.senderName ??
          names[message.senderRef] ??
          spaceText(context, 'member');

/// SCM Core group and room messages with the client's chat rules: bubble
/// skins, five-minute grouping (broken by a new day and the first unread),
/// hover actions (copy, reply) and reply quotes from the loaded history.
class SocialSpaceMessageList extends StatelessWidget {
  const SocialSpaceMessageList({
    required this.spaceKey,
    required this.messages,
    required this.names,
    required this.lastRead,
    required this.onReply,
    super.key,
  });

  /// Oldest first.
  final List<SocialSpaceMessage> messages;
  final String spaceKey;
  final Map<String, String?> names;
  final int lastRead;
  final ValueChanged<SocialSpaceMessage>? onReply;

  @override
  Widget build(BuildContext context) {
    final selfRef = ChatBubbleSkinSourceScope.selfOf(context);
    final byId = {for (final message in messages) message.id: message};
    ChatMessageGroupEntry entry(SocialSpaceMessage message) => (
      senderRef: message.senderRef,
      isSelf: message.isSelf,
      time: message.createdAt,
    );
    return ListView.builder(
      reverse: true,
      itemCount: messages.length,
      itemBuilder: (context, index) {
        final position = messages.length - 1 - index;
        final message = messages[position];
        final previous = position == 0 ? null : messages[position - 1];
        final self = message.isSelf;
        final senderRef = message.senderRef;
        final profileRef = message.profileRef;
        final profileDisabledReason = !self && profileRef == null
            ? AppStrings.of(context).text('avatar.profileUnavailable')
            : null;
        final continued = chatMessageContinues(
          previous == null ? null : entry(previous),
          entry(message),
          breakBefore:
              (!self && senderRef == null) ||
              chatMessageNewDay(previous?.createdAt, message.createdAt) ||
              (previous != null &&
                  previous.sequence <= lastRead &&
                  message.sequence > lastRead),
        );
        final sender = spaceSenderName(context, message, names);
        final replyTo = message.replyToId;
        final original = replyTo == null ? null : byId[replyTo];
        return ChatBubbleSkinBinding(
          key: ValueKey(('space-bubble', spaceKey, message.id)),
          senderRef: self ? selfRef : senderRef,
          builder: (context, skin) => ChatMessageBubble(
            key: ValueKey(message.id),
            skin: skin,
            sentAt: message.createdAt,
            motionId: ('space', spaceKey, message.id),
            incoming: !self,
            continued: continued,
            sender: sender,
            linkSelfName: self,
            userTarget: profileRef == null
                ? null
                : UserTarget('market', profileRef),
            profileDisabledReason: profileDisabledReason,
            avatarWidget: profileDisabledReason != null
                ? UserAvatarMenu(
                    name: sender,
                    target: null,
                    profileDisabledReason: profileDisabledReason,
                    child: SpaceAvatar(name: sender, size: 36),
                  )
                : null,
            time: communicationTime(
              message.createdAt,
              AppStrings.of(context).locale,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (replyTo != null)
                  ChatReplyQuote(
                    author: original == null
                        ? chatReplyText(context, 'member')
                        : spaceSenderName(context, original, names),
                    excerpt: original?.body ?? '',
                    available: original != null,
                  ),
                ChatHoverActions(
                  onReply: onReply == null ? null : () => onReply!(message),
                  copyText: message.body,
                  senderName: sender,
                  child: ChatMentionText(message.body),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
