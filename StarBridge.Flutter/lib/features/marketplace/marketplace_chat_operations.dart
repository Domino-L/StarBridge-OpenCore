import '../../shared/discarded_async_result.dart';
import 'marketplace_chat_outgoing.dart';
import 'marketplace_port.dart';

List<MarketRow> chatRows(MarketRow data) => [
  for (final row in data['rows'] as List? ?? const [])
    if (row is Map)
      row.cast<String, Object?>()
    else
      throw const FormatException('Invalid trade chat row'),
];

/// Preserve definite rejection versus uncertain delivery; callers own the
/// account epoch and merge a confirmed message only if it is still current.
Future<MarketRow?> deliverTradeChatMessage(
  MarketplaceChatPort port,
  String reference,
  MarketChatOutgoing pending,
) async {
  try {
    final data = await port.chat('send', {
      'ref': reference,
      'content': pending.content,
      'orderNumber': ?pending.orderNumber,
      'clientMessageId': pending.clientMessageId,
    });
    pending
      ..status = data['status'] as String? ?? 'uncertain'
      ..reason = data['reason'] as String?;
    return data;
  } on DiscardedAsyncResult {
    rethrow;
  } on MarketplaceTradeError catch (e) {
    pending
      ..status = 'rejected'
      ..reason = e.code;
  } on Object {
    pending.status = 'uncertain';
  }
  return null;
}

int compareTradeChatMessages(MarketRow a, MarketRow b) {
  int? time(MarketRow row) {
    final value = row['time'];
    // Host preserves JSON epoch milliseconds or ISO text from SCM.
    return value is num && value.isFinite
        ? value.toInt() * 1000
        : DateTime.tryParse('$value')?.microsecondsSinceEpoch;
  }

  final at = time(a), bt = time(b);
  final order = at != null && bt != null ? at.compareTo(bt) : 0;
  int id(MarketRow row) => (row['id'] as num?)?.toInt() ?? 0;
  return order == 0 ? id(a).compareTo(id(b)) : order;
}

Future<void> quietTradeChatWork(Future<Object?> Function() work) async {
  try {
    await work();
  } on Object {
    // Focus is best effort.
  }
}

/// Kept outside the line-capped controller; same explicit-open behavior.
Future<void> openTradeChatInScm(
  MarketplaceChatPort port,
  String? reference,
  void Function()? openScm,
) async {
  if (reference == null) return openScm?.call();
  try {
    await port.chat('openScm', {'ref': reference});
  } on MarketplaceTradeError catch (e) {
    if (e.code == 'marketplace.invalid_request') openScm?.call();
  } on Object {
    // The browser opens or it does not; nothing to show here.
  }
}
