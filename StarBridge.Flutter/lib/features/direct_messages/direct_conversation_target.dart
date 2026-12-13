import 'direct_messages_contract.dart';

/// A directory refresh may replace the row while preserving its stable key.
bool sameDirectConversation(Conversation? current, Conversation target) =>
    current != null &&
    (current.ref == target.ref ||
        (current.conversationKey?.isNotEmpty == true &&
            current.conversationKey == target.conversationKey));
