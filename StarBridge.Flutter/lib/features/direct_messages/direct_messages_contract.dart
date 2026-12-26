import '../communities/community_invitation_attachment.dart';
import '../common/chat_room_invitation.dart';
import 'direct_message_receive_polling.dart';
export 'direct_message_read_scope.dart';

String? conversationPresence(String state, Object? value) =>
    state == 'friend' &&
        const {'online', 'away', 'inGame', 'offline'}.contains(value)
    ? value as String
    : null;

final class Conversation {
  const Conversation(
    this.ref,
    this.name,
    this.preview,
    this.time,
    this.unread,
    this.state, {
    this.avatar,
    this.conversationKey,
    this.gameId = '',
    this.presence,
    this.lastOnlineDays,
    this.orderContext,
  });
  final String ref, name, preview, state;
  final String? avatar;
  final String? conversationKey;
  final String gameId;
  final String? presence;
  final int? lastOnlineDays;
  final DirectOrderContext? orderContext;
  final DateTime time;
  final int unread;
  bool get request =>
      state == 'request_incoming' || state == 'request_outgoing';
  Conversation withUnread(int count) => Conversation(
    ref,
    name,
    preview,
    time,
    count,
    state,
    avatar: avatar,
    conversationKey: conversationKey,
    gameId: gameId,
    presence: presence,
    lastOnlineDays: lastOnlineDays,
    orderContext: orderContext,
  );

  Conversation withoutPresence() => presence == null && lastOnlineDays == null
      ? this
      : Conversation(
          ref,
          name,
          preview,
          time,
          unread,
          state,
          avatar: avatar,
          conversationKey: conversationKey,
          gameId: gameId,
          orderContext: orderContext,
        );
}

final class DirectMessage {
  const DirectMessage(
    this.sequence,
    this.id,
    this.incoming,
    this.text,
    this.time,
    this.attachment, {
    this.communityInvitation,
    this.roomInvitation,
    this.replyTo,
    this.clientMessageId,
    this.senderUtcOffsetMinutes,
    this.tradeContext,
    this.kind = 'player',
  });
  final int sequence;
  final String id, text;
  final String kind;
  final bool incoming;
  final DateTime time;
  final int? senderUtcOffsetMinutes;
  final String? attachment;
  final CommunityInvitationAttachment? communityInvitation;
  final ChatRoomInvitation? roomInvitation;
  final String? clientMessageId;
  final DirectOrderContext? tradeContext;

  /// Optional (todo 60): the message this one replies to.
  final DirectMessageReplyTo? replyTo;
}

final class DirectOrderContext {
  const DirectOrderContext(this.reference, this.label);
  final String reference, label;

  static DirectOrderContext? parse(Object? raw) {
    if (raw is! Map || raw['kind'] != 'ORDER') return null;
    final ref = raw['reference'], label = raw['label'];
    if (ref is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(ref) ||
        ref.endsWith('\n') ||
        (label != null && (label is! String || label.length > 200))) {
      return null;
    }
    return DirectOrderContext(ref, label as String? ?? '');
  }

  String get summary => label.isEmpty ? '#$reference' : '$label · #$reference';
}

/// A reply snapshot. [messageId] is the original's id when it may be shown;
/// [incoming] says whether the original came from the other person; null when
/// the Host could not say (then the author shows as the neutral label).
final _replyControls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

final class DirectMessageReplyTo {
  const DirectMessageReplyTo({
    required this.excerpt,
    required this.available,
    this.messageId,
    this.incoming,
  });

  /// A missing or malformed snapshot is no reply at all; the message stays.
  static DirectMessageReplyTo? parse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['messageId'], incoming = raw['incoming'];
    final excerpt = raw['excerpt'], available = raw['available'];
    if (excerpt is! String || excerpt.length > 320 || available is! bool) {
      return null;
    }
    return DirectMessageReplyTo(
      incoming: incoming is bool ? incoming : null,
      excerpt: excerpt.replaceAll(_replyControls, ''),
      available: available,
      messageId: id is String && id.isNotEmpty && id.length <= 256 ? id : null,
    );
  }

  final String? messageId;
  final String excerpt;
  final bool? incoming;
  final bool available;
}

final class DirectPage {
  const DirectPage(
    this.ref,
    this.messages,
    this.oldest,
    this.latest,
    this.hasOlder,
    this.state, {
    this.canSend = false,
    this.localHistoryUnavailable = false,
  });
  final String ref, state;
  final List<DirectMessage> messages;
  final int oldest, latest;
  final bool hasOlder;
  final bool canSend;
  final bool localHistoryUnavailable;
}

final class DirectSendResult {
  const DirectSendResult(this.status, {this.error, this.message});
  final String status;
  final String? error;
  final DirectMessage? message;
}

/// A receipt alone is insufficient: it must identify this exact outgoing text.
bool confirmedDirectSend(
  DirectSendResult result,
  String id,
  String text, {
  DirectOrderContext? order,
}) {
  final message = result.message;
  return const {'sent', 'duplicate', 'request_sent'}.contains(result.status) &&
      message != null &&
      (message.clientMessageId ?? message.id) == id &&
      !message.incoming &&
      message.text == text &&
      message.sequence > 0 &&
      (order == null
          ? message.attachment == null
          : message.attachment == 'trade_order' &&
                message.tradeContext?.reference == order.reference);
}

abstract interface class DirectMessageTradePort {
  /// Core messaging uses SCM identity even when the Host cannot send.
  bool get coreEnabled;
  bool get supportsTradeContext;
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String clientMessageId, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  });
}

bool directMessagesUseCore(DirectMessagesPort port) =>
    port is DirectMessageTradePort &&
    (port as DirectMessageTradePort).coreEnabled;

abstract interface class DirectMessageSender {
  bool get supportsSending;
  Future<DirectSendResult> send(
    String ref,
    String text,
    String clientMessageId,
  );
}

/// Optional on a sender (todo 60): replies, only while the relay has them on.
/// A port whose reply capability can change without any account or scope
/// change (e.g. a window that was hidden when it was asked). Listeners re-read
/// only the capability; drafts and history stay untouched.
abstract interface class DirectMessageReplyCapabilityPort {
  Stream<void> get replyCapabilityChanges;
}

abstract interface class DirectMessageReplyPort {
  /// The last answer for the current scope; false after a refused reply key.
  bool get repliesAvailable;

  /// Cached per bridge session generation and account; failure is false.
  Future<bool> readRepliesAvailable();

  /// Like [DirectMessageSender.send], adding `replyToMessageId` only when
  /// replies were seen on for this scope (otherwise a plain send).
  Future<DirectSendResult> sendReply(
    String ref,
    String text,
    String clientMessageId,
    String replyToMessageId,
  );
}

abstract interface class DirectMessagesPort {
  Stream<void> get invalidations;
  Future<List<Conversation>> directory();
  Future<DirectPage> history(String ref, {int before = 0, int after = 0});
  void cancel();
  Future<void> close();
}

enum DirectMessageInvalidation { refresh, identityLost, identityRefused }

/// Identity loss is delivered before a read can publish a replacement scope.
abstract interface class DirectMessageIdentityPort {
  Stream<DirectMessageInvalidation> get readInvalidations;
}

Stream<DirectMessageInvalidation> directMessageInvalidations(
  DirectMessagesPort port,
) => port is DirectMessageIdentityPort
    ? (port as DirectMessageIdentityPort).readInvalidations
    : port.invalidations.map((_) => DirectMessageInvalidation.refresh);

/// Leaving a conversation drops its reads' results but lets the requests
/// finish, so a late identity failure still reaches every view (0.7.4 TODO 29;
/// cancelling removed the request and its reply was never seen).
abstract interface class DirectMessageDetachPort {
  void detach();
}

void detachDirectMessageReads(DirectMessagesPort port) =>
    port is DirectMessageDetachPort
    ? (port as DirectMessageDetachPort).detach()
    : port.cancel();

/// Published directory updates are read-only. Explicit refresh/initial reads
/// still call directory() and join a fresh owner read.
abstract interface class DirectMessageDirectoryUpdatesPort {
  Future<List<Conversation>> receiveDirectory();
}

abstract interface class DirectMessageReceptionPort {
  DirectMessageReceiveLease observeVisibleReception(bool Function() visible);
}

abstract interface class DirectMessageActivityPort {
  Stream<void> get changes;
}

/// A changed directory was read for another conversation's hint: refresh the
/// visible list without pulling the open conversation's history.
abstract interface class DirectMessageDirectoryActivityPort {
  Stream<void> get directoryChanges;
}

/// Opaque Host-issued targets. Empty means directory reconciliation only.
abstract interface class DirectMessageHintPort {
  Stream<List<String>> get hints;
}

abstract interface class DirectMessageActivityHealthPort {
  bool get activityHealthy;
}

/// Receive scheduling needs DM push support, independently of the existing
/// connection notice/send recovery health (which also accepts HTTP activity).
abstract interface class DirectMessagePushHealthPort {
  bool get pushHealthy;
}

bool directMessageReceptionHealthy(DirectMessagesPort port) =>
    port is DirectMessagePushHealthPort
    ? (port as DirectMessagePushHealthPort).pushHealthy
    : port is DirectMessageActivityHealthPort &&
          (port as DirectMessageActivityHealthPort).activityHealthy;

final class DirectReadReceipt {
  const DirectReadReceipt(this.through, this.unread);
  final int through, unread;
}

abstract interface class DirectReadReceiptPort {
  bool get supportsReadReceipts;
  Future<DirectReadReceipt> markRead(String ref, int through);
}

abstract interface class DirectViewerAvatarPort {
  String? get viewerAvatar;
}

final class DirectReadFailure implements Exception {
  const DirectReadFailure(this.code);
  final String code;
}

/// A later read owns the result in the same account context.
final class DirectReadSuperseded implements Exception {
  const DirectReadSuperseded();
}

final class UnavailableDirectMessages implements DirectMessagesPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async =>
      throw const DirectReadFailure('unavailable');
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => throw const DirectReadFailure('unavailable');
  @override
  void cancel() {}
  @override
  Future<void> close() async {}
}
