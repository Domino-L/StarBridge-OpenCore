import 'community_chat_local_models.dart';
import 'community_chat_port.dart';
import 'community_chat_send_port.dart';

extension CommunityChatOwnSender on List<CommunityChatMessage> {
  String? get lastOwnSenderRef {
    for (final message in reversed) {
      if (message.isSelf && message.senderRef.isNotEmpty) {
        return message.senderRef;
      }
    }
    return null;
  }
}

extension CommunityLocalMessageDelivery on List<CommunityLocalMessage> {
  void settle(
    CommunityChatSendIntent? intent,
    String state, {
    String? error,
    int? sequence,
  }) =>
      where((m) => identical(m.intent, intent)).firstOrNull
          ?.settle(state, error, sequence);
}

/// Only authenticated self-authored history can replace a local bubble.
void reconcileCommunityLocalMessages(
  List<CommunityLocalMessage> localMessages,
  List<CommunityChatMessage> history,
) {
  localMessages.removeWhere(
    (local) => history.any(
      (message) =>
          message.isSelf &&
          (message.localRequestId == local.intent.requestId ||
              local.sequence != null && message.sequence == local.sequence),
    ),
  );
}
