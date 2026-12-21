import '../../shared/draft_submission.dart';
import '../common/ordered_send_queue.dart';
import 'direct_messages_contract.dart';

export '../common/ordered_send_queue.dart' show DirectOutgoingState;

final class DirectOutgoing extends OrderedOutgoing {
  DirectOutgoing._(
    super.id,
    this.ref,
    this.conversationKey,
    super.text,
    super.time, {
    this.replyToMessageId,
    this.order,
    this.tradeReply,
  });

  /// Todo 60: the original's message id when this message is a reply.
  final String? replyToMessageId;
  final DirectOrderContext? order;
  final bool? tradeReply;
  String ref;
  final String? conversationKey;
  @override
  String get queueKey => conversationKey ?? ref;
  DraftSubmission? submission;

  bool belongsTo(Conversation row) =>
      row.ref == ref ||
      (conversationKey?.isNotEmpty == true &&
          row.conversationKey == conversationKey);
}

/// Per-conversation, in-order sending of the user's own messages.
///
/// A retry is never a blind replay: the same `clientMessageId` and text are
/// sent again, and the relay deduplicates exactly on (sender, id) and returns
/// `duplicate` for a message that already arrived. Only transport-uncertain
/// outcomes retry automatically (bounded); explicit rejections fail at once
/// and wait for the user.
final class DirectMessageSendQueue
    extends OrderedSendQueue<DirectOutgoing, DirectSendResult> {
  DirectMessageSendQueue({
    required this.sender,
    required super.changed,
    required this.onResult,
    super.retryDelays,
    super.prepare,
    super.confirmed,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const defaultRetryDelays = OrderedSendQueue.defaultRetryDelays;
  final DirectMessageSender? Function() sender;
  final DateTime Function() _now;
  @override
  final void Function(DirectOutgoing, DirectSendResult) onResult;

  List<DirectOutgoing> forConversation(Conversation? row) => row == null
      ? const []
      : List.unmodifiable(entries.where((entry) => entry.belongsTo(row)));

  DirectOutgoing enqueue(
    Conversation row,
    String text, {
    String? replyToMessageId,
    DirectOrderContext? order,
    bool? tradeReply,
    void Function(DirectOutgoing)? created,
    void Function()? accepted,
  }) {
    final id = newDraftMessageId();
    final message = DirectOutgoing._(
      id,
      row.ref,
      row.conversationKey,
      text,
      _now(),
      replyToMessageId: replyToMessageId,
      order: order,
      tradeReply: tradeReply,
    );

    return submit(message, created: created, accepted: accepted);
  }

  void restore(Conversation row, DraftSubmission token) {
    if (entries.any((e) => e.id == token.id)) return;
    final value = token.value;
    final message = DirectOutgoing._(
      token.id,
      row.ref,
      row.conversationKey,
      (value['text'] as String).trim(),
      _now(),
      replyToMessageId:
          value['tradeReply'] as String? ??
          token.binding['replyToMessageId'] as String?,
      order: DirectOrderContext.parse(value['order']),
      tradeReply: value['tradeReply'] != null,
    )..submission = token;
    restoreFailed(message);
  }

  /// A Host-issued conversation reference was renewed for the same key.
  void renewReference(Conversation row) {
    for (final entry in entries.where((entry) => entry.belongsTo(row))) {
      entry.ref = row.ref;
    }
  }

  /// History is authoritative: a message present there is done (sent or not
  /// this attempt). Its local copy is dropped so it is never shown twice.
  void reconcile(Iterable<DirectMessage> history) {
    final ids = {
      for (final message in history)
        if (!message.incoming) message.clientMessageId ?? message.id,
    };
    reconcileWhere((entry) => ids.contains(entry.id));
  }

  @override
  Future<DirectSendResult> Function(DirectOutgoing)? resolveSender() {
    final port = sender();
    if (port == null || !port.supportsSending) return null;
    return (message) {
      final reply = message.replyToMessageId;
      return (message.order != null || message.tradeReply == true)
          ? port is DirectMessageTradePort
                ? (port as DirectMessageTradePort).sendTrade(
                    message.ref,
                    message.text,
                    message.id,
                    order: message.order,
                    tradeReplyTo: message.tradeReply == true ? reply : null,
                  )
                : Future.value(
                    const DirectSendResult('rejected', error: 'unavailable'),
                  )
          : reply != null && port is DirectMessageReplyPort
          ? (port as DirectMessageReplyPort).sendReply(
              message.ref,
              message.text,
              message.id,
              reply,
            )
          : port.send(message.ref, message.text, message.id);
    };
  }

  @override
  bool confirms(DirectOutgoing message, DirectSendResult result) =>
      confirmedDirectSend(
        result,
        message.id,
        message.text,
        order: message.order,
      );

  @override
  String? rejection(DirectSendResult result) =>
      result.status == 'rejected' ? result.error ?? 'rejected' : null;
}
