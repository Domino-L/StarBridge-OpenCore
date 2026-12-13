import 'marketplace_chat_outgoing.dart';

enum TradePendingLoad { loading, loaded, failed }

/// One queue and one read result per conversation, including while off screen.
final class TradeChatPending {
  final messages = <MarketChatOutgoing>[];
  TradePendingLoad load = TradePendingLoad.loaded;
}
