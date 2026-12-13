import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../common/chat_message_grouping.dart';
import 'community_chat_controller.dart';
import 'community_chat_holo_effects.dart';
import 'community_chat_holo_parts.dart';
import 'community_chat_port.dart';
import 'community_local_message_tile.dart';
import 'community_own_avatar.dart';

/// Messages from one sender within this window form a group: avatar and
/// name once, the rest close below (D203, Telegram-like grouping).
const communityChatGroupWindow = chatMessageGroupWindow;

ChatMessageGroupEntry _groupEntry(CommunityChatMessage message) => (
  senderRef: message.senderRef,
  isSelf: message.isSelf,
  time: message.createdAt,
);

/// Whether [message] continues [before]'s group. A day break or the unread
/// line in between always starts a new group.
bool communityChatContinues(
  CommunityChatMessage? before,
  CommunityChatMessage message, {
  required bool breakBefore,
}) => chatMessageContinues(
  before == null ? null : _groupEntry(before),
  _groupEntry(message),
  breakBefore: breakBefore,
);

/// One row of the organization chat list: the day break, the unread line
/// and the message tile, which learns whether it continues a group.
Widget communityChatListItem({
  required bool holo,
  required CommunityChatMessage? before,
  required CommunityChatMessage message,
  required bool unread,
  required Widget Function(bool continued) tile,
}) {
  final day = holo && communityChatNewDay(before?.createdAt, message.createdAt);
  final firstUnread = holo && unread;
  final shown = tile(
    holo &&
        communityChatContinues(
          before,
          message,
          breakBefore: day || firstUnread,
        ),
  );
  if (!day && !firstUnread) return shown;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (day) CommunityChatDayBreak(message.createdAt),
      if (firstUnread) const CommunityChatUnreadBreak(),
      shown,
    ],
  );
}

/// A message of your own that is still sending, failed or waiting.
Widget communityChatLocalItem({
  required CommunityChatController model,
  required CommunityLocalMessage? newest,
  required CommunityLocalMessage local,
  required CommunityChatPort port,
  required InteractionSource source,
}) {
  // D543: laid out like its server copy will be (same group, same day
  // break), so nothing moves when the server copy takes its place.
  // A failed or unknown copy stays local after this one is confirmed, so
  // the neighbour is the last copy still going through, else the server's.
  final index = model.localMessages.indexOf(local);
  CommunityLocalMessage? before;
  for (final earlier in model.localMessages.take(index < 0 ? 0 : index)) {
    if (earlier.state == 'sending' || earlier.state == 'sent') before = earlier;
  }
  final last = model.messages.lastOrNull;
  final ChatMessageGroupEntry? entry = before != null
      ? (senderRef: null, isSelf: true, time: before.createdAt)
      : last == null
      ? null
      : (senderRef: null, isSelf: last.isSelf, time: last.createdAt);
  final newDay = chatMessageNewDay(entry?.time, local.createdAt);
  return CommunityLocalMessageTile(
    key: ObjectKey(local),
    newDay: newDay,
    statusLine: identical(newest, local),
    continued: chatMessageContinues(entry, (
      senderRef: null,
      isSelf: true,
      time: local.createdAt,
    ), breakBefore: newDay),
    message: local,
    senderRef: model.ownSenderRef,
    source: source,
    composerOccupied: model.draft.isNotEmpty || model.draftAttachment != null,
    avatar: port is CommunityOwnAvatarSource
        ? (port as CommunityOwnAvatarSource).ownAvatarImageData
        : null,
    onRetry: model.canRetry(local) ? () => model.submit(retry: local) : null,
    onRestore: model.canRestore(local)
        ? () => model.restoreLocalDraft(local)
        : null,
    onCheck: model.loading ? null : () => model.refresh(silent: true),
  );
}
