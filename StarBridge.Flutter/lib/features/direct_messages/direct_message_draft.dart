import 'dart:async';

import 'direct_messages_contract.dart';
import '../../shared/draft_submission.dart';
import '../../shared/draft_flush.dart';

/// Composer state for the selected conversation, including a single trade context.
final class DirectMessageDraft {
  DirectMessageDraft(this._changed);

  final void Function() _changed;
  String text = '';
  String _stamp = newDraftRevision();
  int revision = 0;
  int mutation = 0;
  String? status;
  DirectOrderContext? _order;
  String? _tradeReply;
  Timer? _confirmedHint;

  DirectOrderContext? get order => _order;
  Map<String, Object?> get snapshot => {
    if (text.isNotEmpty || _order != null || _tradeReply != null)
      'revision': _stamp,
    if (text.isNotEmpty) 'text': text,
    if (_order != null)
      'order': {
        'kind': 'ORDER',
        'reference': _order!.reference,
        'label': _order!.label,
      },
    if (_tradeReply != null) 'tradeReply': _tradeReply,
  };
  void restore(Map<String, Object?> value) {
    _stamp = value['revision'] as String? ?? newDraftRevision();
    text = value['text'] as String? ?? '';
    _order = DirectOrderContext.parse(value['order']);
    _tradeReply = value['tradeReply'] as String?;
    revision++;
  }

  bool get hasTradeContext => _order != null || _tradeReply != null;
  bool get hasDraft => text.isNotEmpty || _order != null;
  bool get hasSendableText =>
      text.trim().isNotEmpty && text.trim().length <= 1000;

  void setOrder(DirectOrderContext? order) {
    DraftFlushRegistry.edited();
    _stamp = newDraftRevision();
    mutation++;
    _order = order;
    _tradeReply = null;
    _changed();
  }

  void setTradeReply(String? reply) {
    DraftFlushRegistry.edited();
    _stamp = newDraftRevision();
    mutation++;
    _tradeReply = reply;
    if (reply != null) _order = null;
    _changed();
  }

  void edit(String value) {
    DraftFlushRegistry.edited();
    _stamp = newDraftRevision();
    mutation++;
    if (value.isEmpty && text.isNotEmpty) {
      _order = null;
      _tradeReply = null;
    }
    text = value;
    if (const {'sent', 'request_sent'}.contains(status)) _clearHint();
    _changed();
  }

  ({String text, DirectOrderContext? order, String? tradeReply}) take() {
    final result = (text: text.trim(), order: _order, tradeReply: _tradeReply);
    clear();
    return result;
  }

  void clear() {
    _stamp = newDraftRevision();
    mutation++;
    _clearHint();
    text = '';
    _order = null;
    _tradeReply = null;
    revision++;
  }

  void accepted(Object? revision) {
    if (snapshot['revision'] != revision) return;
    clear();
  }

  void _clearHint() {
    _confirmedHint?.cancel();
    _confirmedHint = null;
    status = null;
  }

  void showConfirmedHint(String value) {
    _confirmedHint?.cancel();
    status = value;
    _confirmedHint = Timer(const Duration(seconds: 3), () {
      _confirmedHint = null;
      if (status != value) return;
      status = null;
      _changed();
    });
    _changed();
  }

  void dispose() => _confirmedHint?.cancel();
}
