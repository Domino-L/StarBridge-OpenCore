import 'marketplace_chat_outgoing.dart';
import 'marketplace_chat_sending.dart';
import 'marketplace_port.dart';
import 'marketplace_read_round.dart';

/// Contact lookup shares the controller's account fence and pending-open path.
mixin MarketplaceChatContacts on MarketplaceChatSending {
  bool Function(MarketRow, MarketChatAttachment?)? get onUnifiedOpen;
  List<MarketRow> get conversations;
  set conversations(List<MarketRow> value);
  void requestOpen(String reference, {MarketChatAttachment? attach});

  /// 订单详情「联系卖家」: the Host finds the seller from the order and opens
  /// (or creates) the conversation. False when SCM refused or is unreachable.
  Future<bool> openOrder(
    String orderNumber, {
    MarketChatAttachment? attach,
  }) async {
    final current = captureChatSendOwner();
    try {
      final row = await port.chat('openOrder', {'orderNumber': orderNumber});
      final reference = row['ref'];
      if (!current() || reference is! String) return false;
      if (onUnifiedOpen case final open?) return open(row, attach);
      if (!conversations.any((c) => c['ref'] == reference)) {
        conversations = [row, ...conversations];
        notifyChatSend();
      }
      requestOpen(reference, attach: attach);
      return true;
    } on Object {
      return false;
    }
  }

  /// Ensure first contact exists before asking the messages view to open it.
  Future<bool> openCounterparty(
    String reference, {
    MarketChatAttachment? attach,
  }) async {
    final current = captureChatSendOwner();
    try {
      if (onUnifiedOpen case final open?) {
        final row = await port.chat('open', {'ref': reference});
        return current() && open(row, attach);
      }
      if (!conversations.any((row) => row['ref'] == reference)) {
        final row = await port.chat('open', {'ref': reference});
        if (!current() || row['ref'] != reference) {
          return false;
        }
        conversations = [
          row,
          ...conversations.where((r) => r['ref'] != reference),
        ];
        notifyChatSend();
      }
      if (!current()) return false;
      requestOpen(reference, attach: attach);
      return true;
    } on Object {
      return false;
    }
  }

  MarketRow? get openConversation;
  Future<void> loadConversations({
    bool automatic = false,
    MarketplaceReadRound? round,
  });

  /// The open conversation's block when this client can lift it here
  /// (the Host sends blockRef only while I block the member).
  String? get blockRef {
    final records = port;
    if (records is! MarketplaceRecordsPort ||
        !(records as MarketplaceRecordsPort).recordsSupported) {
      return null;
    }
    return switch (openConversation?['blockRef']) {
      final String ref when ref.isNotEmpty => ref,
      _ => null,
    };
  }

  bool unblocking = false;

  /// 解除拉黑 from the conversation; true when SCM confirmed. The list is read
  /// again either way, so the banner shows SCM's state.
  Future<bool> unblock() async {
    final reference = blockRef;
    if (reference == null || unblocking) return false;
    final current = captureChatSendOwner();
    unblocking = true;
    notifyChatSend();
    var confirmed = false;
    try {
      final data = await (port as MarketplaceRecordsPort).records('unblock', {
        'ref': reference,
      });
      confirmed = data['confirmed'] == true;
    } on Object {
      // The read below shows the real state.
    } finally {
      unblocking = false;
      if (current()) await loadConversations();
    }
    return confirmed;
  }
}
