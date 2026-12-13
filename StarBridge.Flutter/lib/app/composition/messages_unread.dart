import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../features/marketplace/marketplace_chat_controller.dart';

/// The title bar's messages count: direct messages plus SCM trade messages
/// (user 11-22: a trade message must show on the chat icon). Trade messages
/// count only while trade chat is supported; neither source goes below 0.
/// C7: SCM Core groups (now in the messages page) count too.
ValueListenable<int>? composeMessagesUnread(
  ValueListenable<int>? direct,
  MarketplaceChatController? trade, {
  ValueListenable<int>? groups,
}) => direct == null && trade == null && groups == null
    ? null
    : _MessagesUnread(direct, trade, groups);

class _MessagesUnread implements ValueListenable<int> {
  _MessagesUnread(this._direct, this._trade, this._groups)
    : _sources = Listenable.merge([_direct, _trade?.unreadValue, _groups]);

  final ValueListenable<int>? _direct;
  final ValueListenable<int>? _groups;
  final MarketplaceChatController? _trade;
  final Listenable _sources;

  @override
  int get value =>
      max(0, _direct?.value ?? 0) +
      max<int>(0, _groups?.value ?? 0) +
      (switch (_trade) {
        final trade? when trade.supported => max(0, trade.unreadValue.value),
        _ => 0,
      });

  @override
  void addListener(VoidCallback listener) => _sources.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _sources.removeListener(listener);
}
