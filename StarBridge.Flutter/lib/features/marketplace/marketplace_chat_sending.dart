import '../../shared/discarded_async_result.dart';
import '../../shared/conversation_drafts.dart';
import '../../shared/draft_submission.dart';

import 'package:flutter/foundation.dart';

import 'marketplace_chat_operations.dart';
import 'marketplace_chat_outgoing.dart';
import 'marketplace_chat_pending.dart';
import 'marketplace_port.dart';

/// Outgoing state stays on the controller; owner callbacks reject late replies.
mixin MarketplaceChatSending on ChangeNotifier {
  MarketplaceChatPort get port;
  String? get openRef;
  final _pending = <String, TradeChatPending>{};
  String? get _conversationKey => openRef == null ? null : 'trade:$openRef';
  TradeChatPending? get _currentPending => _pending[_conversationKey];
  List<MarketChatOutgoing> get outgoing =>
      List.unmodifiable(_currentPending?.messages ?? const []);
  ConversationDrafts? sendDrafts;
  String? sendDraftKey;
  bool get pendingDraftsLoaded =>
      _currentPending?.load == TradePendingLoad.loaded ||
      _currentPending == null && sendDrafts == null;
  bool get pendingDraftsFailed =>
      _currentPending?.load == TradePendingLoad.failed;
  int _restoreEpoch = 0;

  void switchChatSendOwner(String? reference) {
    _restoreEpoch++;
    sendDraftKey = null;
    if (reference != null) {
      final state = _pending.putIfAbsent(
        'trade:$reference',
        TradeChatPending.new,
      );
      state.load = sendDrafts == null
          ? TradePendingLoad.loaded
          : TradePendingLoad.loading;
    }
  }

  void clearChatSends() {
    _restoreEpoch++;
    _pending.clear();
  }

  Future<void> Function(DraftSubmission)? draftConfirmed;
  Future<void> restorePendingDrafts(
    ConversationDrafts? drafts,
    String? key,
    Future<void> Function(DraftSubmission) confirm,
  ) async {
    if (key != _conversationKey) return;
    draftConfirmed = confirm;
    if (identical(drafts, sendDrafts) && key == sendDraftKey) return;
    if (sendDrafts != null && !identical(drafts, sendDrafts)) _pending.clear();
    sendDrafts = drafts;
    sendDraftKey = key;
    if (key == null) return;
    final state = _pending.putIfAbsent(key, TradeChatPending.new);
    if (drafts == null) {
      state.load = TradePendingLoad.loaded;
      return;
    }
    await _loadPending(drafts, key, state);
  }

  Future<void> retryPendingDrafts() async {
    final drafts = sendDrafts, key = sendDraftKey, state = _currentPending;
    if (drafts == null ||
        key != _conversationKey ||
        key == null ||
        state?.load != TradePendingLoad.failed) {
      return;
    }
    state!.load = TradePendingLoad.loading;
    notifyChatSend();
    await _loadPending(drafts, key, state);
  }

  Future<void> _loadPending(
    ConversationDrafts drafts,
    String key,
    TradeChatPending state,
  ) async {
    state.load = TradePendingLoad.loading;
    final epoch = ++_restoreEpoch;
    final owner = captureChatSendOwner();
    bool current() =>
        owner() &&
        epoch == _restoreEpoch &&
        identical(sendDrafts, drafts) &&
        sendDraftKey == key &&
        _conversationKey == key;
    final List<DraftSubmission> tokens;
    try {
      tokens = await drafts.pendingSubmissions(key);
    } catch (_) {
      if (current()) {
        state.load = TradePendingLoad.failed;
        notifyChatSend();
      }
      return;
    }
    if (!current()) return;
    // Keep live objects so an in-flight send still blocks a duplicate Enter.
    for (final token in tokens) {
      if (token.key != key ||
          state.messages.any((m) => m.clientMessageId == token.id)) {
        continue;
      }
      state.messages.add(
        MarketChatOutgoing(
          token.value['text'] as String,
          orderNumber: (token.value['order'] as Map?)?['number'] as String?,
          id: token.id,
          submission: token,
        )..status = 'uncertain',
      );
    }
    await reconcileSendHistory(sendHistory);
    if (!current()) return;
    state.load = TradePendingLoad.loaded;
    notifyChatSend();
  }

  Future<void> reconcileSendHistory(Iterable<MarketRow> rows) async {
    final state = _currentPending, drafts = sendDrafts;
    final confirm = draftConfirmed, key = _conversationKey;
    final owner = captureChatSendOwner();
    if (state == null) return;
    final ids = {
      for (final row in rows)
        if (row['mine'] == true) '${row['clientMessageId'] ?? row['id']}',
    };
    for (final pending in state.messages.toList()) {
      if (!owner() || _conversationKey != key) return;
      if (!ids.contains(pending.clientMessageId)) continue;
      pending.status = 'sent';
      try {
        await _confirm(pending, drafts, confirm);
      } catch (_) {
        pending.status = 'uncertain';
        continue;
      }
      state.messages.remove(pending);
    }
  }

  Future<void> _confirm(
    MarketChatOutgoing pending,
    ConversationDrafts? drafts,
    Future<void> Function(DraftSubmission)? confirm,
  ) async {
    final token = pending.submission;
    if (token != null) {
      await drafts?.confirm(token);
      await confirm?.call(token);
    }
  }

  bool Function() captureChatSendOwner();
  String? takeChatSendOrder();
  void notifyChatSend();
  void mergeChatSend(String reference, MarketRow message);
  Iterable<MarketRow> get sendHistory => const [];
  Future<bool> send(
    String text, {
    String? orderNumber,
    DraftSubmission? submission,
  }) async {
    final reference = openRef;
    final content = text.trim();
    if (!pendingDraftsLoaded ||
        reference == null ||
        content.isEmpty ||
        content.length > 150 ||
        submission != null && submission.key != _conversationKey) {
      return false;
    }
    orderNumber ??= takeChatSendOrder();
    final existing = outgoing
        .where(
          (m) => submission != null
              ? m.submission?.value['revision'] ==
                        submission.value['revision'] &&
                    m.orderNumber == orderNumber
              : m.content == content && m.orderNumber == orderNumber,
        )
        .firstOrNull;
    if (existing != null) {
      if (existing.status != 'sending') await resend(existing);
      return existing.status == 'sent';
    }
    final pending = MarketChatOutgoing(
      content,
      orderNumber: orderNumber,
      id: submission?.id,
      submission: submission,
    );
    final state = _pending.putIfAbsent(
      'trade:$reference',
      TradeChatPending.new,
    );
    state.messages.add(pending);
    await _deliver(reference, pending, state);
    return pending.status == 'sent';
  }

  /// Sends a refused or unanswered message again, as the same message.
  Future<void> resend(MarketChatOutgoing pending) async {
    final reference = openRef;
    if (!pendingDraftsLoaded ||
        reference == null ||
        pending.status == 'sending' ||
        !_ownsCurrent(pending)) {
      return;
    }
    pending
      ..status = 'sending'
      ..reason = null;
    await _deliver(reference, pending, _currentPending!);
  }

  bool _ownsCurrent(MarketChatOutgoing message) =>
      _conversationKey != null &&
      (message.submission == null ||
          message.submission!.key == _conversationKey) &&
      (_currentPending?.messages.contains(message) ?? false);

  Future<void> _deliver(
    String reference,
    MarketChatOutgoing pending,
    TradeChatPending state,
  ) async {
    final current = captureChatSendOwner();
    final drafts = sendDrafts, confirm = draftConfirmed;
    notifyChatSend();
    final MarketRow? data;
    try {
      if (pending.submission != null) {
        await drafts?.begin(pending.submission!);
      }
      if (!current()) {
        pending.status = 'uncertain';
        if (outgoing.contains(pending)) notifyChatSend();
        return;
      }
      data = await deliverTradeChatMessage(port, reference, pending);
    } on DiscardedAsyncResult {
      pending.status = 'uncertain';
      if (current()) notifyChatSend();
      return;
    } catch (_) {
      pending.status = 'uncertain';
      if (current()) notifyChatSend();
      return;
    }
    if (!current()) {
      pending.status = 'uncertain';
      if (outgoing.contains(pending)) notifyChatSend();
      return;
    }
    if (pending.status == 'sent') {
      try {
        await _confirm(pending, drafts, confirm);
      } catch (_) {
        pending.status = 'uncertain';
        if (current()) notifyChatSend();
        return;
      }
      if (!current()) return;
      state.messages.removeWhere(
        (m) => m.clientMessageId == pending.clientMessageId,
      );
      final message = data?['message'];
      if (message is Map) {
        mergeChatSend(reference, {
          ...message.cast<String, Object?>(),
          if (pending.orderNumber != null &&
              (message['quote'] is! Map ||
                  (message['quote'] as Map)['type'] != 'order'))
            'attachmentMissing': true,
        });
      }
    }
    notifyChatSend();
  }

  Future<void> dismiss(MarketChatOutgoing message) async {
    if (!_ownsCurrent(message)) return;
    final state = _currentPending!, drafts = sendDrafts;
    if (message.submission != null) {
      await drafts?.discard(message.submission!);
    }
    if (state.messages.remove(message)) notifyChatSend();
  }
}
