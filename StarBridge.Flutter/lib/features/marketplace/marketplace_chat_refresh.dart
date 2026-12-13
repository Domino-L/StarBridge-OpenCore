import 'marketplace_read_round.dart';

/// Standalone reads own a deadline; refresh stages borrow the same deadline.
Future<T> readTradeChat<T>(
  MarketplaceReadRound? shared,
  Future<T> Function() request,
) async {
  final round = shared ?? MarketplaceReadRound();
  try {
    return await round.read(request);
  } finally {
    if (shared == null) round.close();
  }
}

/// Each stage confirms its own stale refusal within this shared deadline.
/// Recovery during an admitted list read never restarts the whole batch.
Future<void> refreshTradeChatReads({
  required bool Function() stop,
  bool unreadFirst = false,
  required Future<void> Function(MarketplaceReadRound) conversations,
  required Future<void> Function(MarketplaceReadRound) unread,
  required Future<void> Function(MarketplaceReadRound) history,
}) async {
  final round = MarketplaceReadRound();
  bool stopped() => round.expired || stop();
  try {
    if (stopped()) return;
    if (unreadFirst) {
      await unread(round);
      if (stopped()) return;
    }
    await conversations(round);
    if (stopped()) return;
    if (!unreadFirst) {
      await unread(round);
      if (stopped()) return;
    }
    await history(round);
  } finally {
    round.close();
  }
}
