import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../common/chat_bubble_skin_source.dart';
import '../common/chat_message_grouping.dart';
import '../common/chat_reply_widgets.dart';
import '../direct_messages/chat_message_bubble.dart';
import '../direct_messages/direct_message_outgoing_bubble.dart';
import '../direct_messages/communication_time_formatter.dart';
import '../common/user_avatar_menu.dart';
import '../common/ordered_send_queue.dart';
import 'bridge_social_spaces.dart';
import 'group_pending_drafts.dart';
import 'lobby/space_avatar.dart';
import 'social_space_controls.dart';

String spaceSenderName(
  BuildContext context,
  SocialSpaceMessage message,
  Map<String, String?> names,
) => message.isSelf
    ? AppStrings.of(context).text('direct.me')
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
    this.outgoing = const [],
    this.onRetry,
    this.avatars = const {},
    this.selfAvatar,
    super.key,
  });

  /// Member avatar links by member ref, and the viewer's own (from the
  /// member list): the history carries none (user 12-13: "你" squares).
  final Map<String, String?> avatars;
  final String? selfAvatar;

  /// Oldest first.
  final List<SocialSpaceMessage> messages;
  final List<SpaceOutgoing> outgoing;
  final ValueChanged<String>? onRetry;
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
    final (:timeline, :pinned) = orderedMessageTimeline(
      messages,
      outgoing,
      (message) => message.createdAt,
    );
    final rows = [...timeline, ...pinned];
    Widget pending(SpaceOutgoing message, Object? previous) {
      final before = switch (previous) {
        SpaceOutgoing(:final time) => time,
        SocialSpaceMessage(isSelf: true, :final createdAt) => createdAt,
        _ => null,
      };
      return OutgoingMessageBubble(
        key: ValueKey('group-pending-${message.id}'),
        id: message.id,
        state: message.state,
        sentAt: message.time,
        sender: AppStrings.of(context).text('direct.me'),
        avatar: selfAvatar,
        senderRef: selfRef,
        continued:
            before != null &&
            !chatMessageNewDay(before, message.time) &&
            message.time.difference(before).abs() < chatMessageGroupWindow,
        onRetry: onRetry == null ? null : () => onRetry!(message.id),
        child: Text(message.text),
      );
    }

    return ListView.builder(
      reverse: true,
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final position = rows.length - 1 - index;
        final row = rows[position];
        final prior = position == 0 ? null : rows[position - 1];
        if (row is SpaceOutgoing) return pending(row, prior);
        final message = row as SocialSpaceMessage;
        final previous = prior is SocialSpaceMessage ? prior : null;
        final self = message.isSelf;
        final senderRef = message.senderRef;
        final profileRef = message.profileRef;
        final target = profileRef == null
            ? null
            : UserTarget('market', profileRef);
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
          senderUtcOffsetMinutes: message.senderUtcOffsetMinutes,
          profileTarget: self ? null : target,
          builder: (context, skin) => ChatMessageBubble(
            key: ValueKey(message.id),
            skin: skin,
            sentAt: message.createdAt,
            motionId: ('space', spaceKey, message.id),
            incoming: !self,
            continued: continued,
            sender: sender,
            linkSelfName: self,
            userTarget: target,
            profileDisabledReason: profileDisabledReason,
            avatar: self ? selfAvatar : avatars[senderRef],
            allowProfileUrl: true,
            avatarWidget: profileDisabledReason != null
                ? UserAvatarMenu(
                    name: sender,
                    target: null,
                    profileDisabledReason: profileDisabledReason,
                    child: SpaceAvatar(
                      name: sender,
                      link: avatars[senderRef],
                      size: 36,
                    ),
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
