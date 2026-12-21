import '../../features/common/last_online_days.dart';
import '../../features/common/message_utc_offset.dart';
import '../../features/direct_messages/direct_messages_module.dart';
import '../../features/common/chat_room_invitation.dart';
import '../../features/communities/community_invitation_attachment.dart';
import '../../features/notifications/notification_inbox_controller.dart';

Map<String, Object?> encodeConversation(Conversation c) => {
  'ref': c.ref,
  'name': c.name,
  'preview': c.preview,
  'time': c.time.toIso8601String(),
  'unread': c.unread,
  'state': c.state,
  'avatar': c.avatar,
  'key': c.conversationKey,
  'gameId': c.gameId,
  if (c.orderContext case final order?)
    'orderContext': {'reference': order.reference, 'label': order.label},
  'presence': conversationPresence(c.state, c.presence),
  'lastOnlineDays': c.state == 'friend' ? c.lastOnlineDays : null,
};
Conversation decodeConversation(Map c) => Conversation(
  c['ref'] as String,
  c['name'] as String,
  c['preview'] as String,
  DateTime.parse(c['time'] as String),
  c['unread'] as int,
  c['state'] as String,
  avatar: c['avatar'] as String?,
  conversationKey: c['key'] as String?,
  gameId: c['gameId'] as String? ?? '',
  orderContext: switch (c['orderContext']) {
    {'reference': final String ref, 'label': final String label}
        when ref.isNotEmpty =>
      DirectOrderContext(ref, label),
    _ => null,
  },
  presence: conversationPresence(c['state'] as String, c['presence']),
  lastOnlineDays: c['state'] == 'friend'
      ? readLastOnlineDays(c['lastOnlineDays'])
      : null,
);
Map<String, Object?> encodeMessage(DirectMessage m) => {
  'sequence': m.sequence,
  'id': m.id,
  'incoming': m.incoming,
  'text': m.text,
  'time': m.time.toIso8601String(),
  'attachment': m.attachment,
  'kind': m.kind,
  'clientMessageId': m.clientMessageId,
  'senderUtcOffsetMinutes': ?m.senderUtcOffsetMinutes,
  if (m.tradeContext case final order?)
    'tradeContext': {
      'kind': 'ORDER',
      'reference': order.reference,
      'label': order.label,
    },
  if (m.replyTo case final reply?)
    'replyTo': {
      'messageId': reply.messageId,
      'incoming': reply.incoming,
      'excerpt': reply.excerpt,
      'available': reply.available,
    },
  if (m.roomInvitation case final room?) 'roomInvite': room.toJson(),
  if (m.communityInvitation case final invite?)
    'invite': {
      'title': invite.title,
      'summary': invite.summary,
      'inviteCode': invite.inviteCode,
      'expiresAt': invite.expiresAt?.toIso8601String(),
    },
};
DirectMessage decodeMessage(Map m) => DirectMessage(
  m['sequence'] as int,
  m['id'] as String,
  m['incoming'] as bool,
  m['text'] as String,
  DateTime.parse(m['time'] as String),
  m['attachment'] as String?,
  kind: m['kind'] as String? ?? 'player',
  clientMessageId: m['clientMessageId'] as String?,
  senderUtcOffsetMinutes: parseSenderUtcOffsetMinutes(
    m['senderUtcOffsetMinutes'],
  ),
  tradeContext: DirectOrderContext.parse(m['tradeContext']),
  replyTo: DirectMessageReplyTo.parse(m['replyTo']),
  communityInvitation: m['invite'] is Map
      ? CommunityInvitationAttachment.parse(m['invite'] as Map)
      : null,
  roomInvitation: m['roomInvite'] is Map
      ? ChatRoomInvitation.parse(m['roomInvite'] as Map)
      : null,
);
Map<String, Object?> encodeInbox(InboxItem i) => {
  'reference': i.reference,
  if (i.eventKey != null) 'eventKey': i.eventKey,
  'category': i.category,
  'priority': i.priority,
  'title': i.title,
  'body': i.body,
  'createdAt': i.created.toIso8601String(),
  'read': i.read,
  'actionTarget': i.target,
  'actionEntityId': i.actionEntityId,
  'activityKind': ?i.activityKind,
  'actionLabel': i.action,
  'isAvailable': i.available,
};
Map<String, Object?> encodeDirectPage(DirectPage page) => {
  'ref': page.ref,
  'messages': page.messages.map(encodeMessage).toList(),
  'oldest': page.oldest,
  'latest': page.latest,
  'hasOlder': page.hasOlder,
  'state': page.state,
  'canSend': page.canSend,
  'localHistoryUnavailable': page.localHistoryUnavailable,
};

/// The explicitly allowed trade RPCs at the primary window boundary.
const windowTradeOperations = {
  'displayed',
  'conversations',
  'history',
  'openScm',
  'open',
  'openOrder',
  'read',
  'unread',
  'send',
  'focus',
};
