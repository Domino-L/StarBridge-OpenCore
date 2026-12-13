import '../../app/routing/chat_window_entry.dart';

import 'package:flutter/material.dart';

import 'marketplace_chat_controller.dart';
import 'marketplace_controller.dart';
import 'marketplace_port.dart';
import 'marketplace_trade_chat_copy.dart';
import 'marketplace_widgets.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';

/// 交易单「私信对方」 / 订单详情「联系卖家」 (0.7.2 G9): open the conversation in
/// 好友与私信 · 交易消息. Only an order detail supplies an order attachment.
const tradeChatEntryCopy = <String, List<String>>{
  '私信对方': ['私信对方', '私訊對方', 'Message them'],
  '联系卖家': ['联系卖家', '聯絡賣家', 'Contact seller'],
  '联系买家': ['联系买家', '聯絡買家', 'Contact buyer'],
  '暂时打不开会话，请稍后再试。': [
    '暂时打不开会话，请稍后再试。',
    '暫時無法開啟對話，請稍後再試。',
    'Could not open the conversation. Try again shortly.',
  ],
};

MarketChatAttachment? tradeChatAttachment(MarketRow row) {
  final number = row['orderNumber'];
  if (number is! String ||
      number.length > 64 ||
      !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(number) ||
      number.endsWith('\n')) {
    return null;
  }
  final name = row['itemsName'] ?? row['productName'] ?? row['name'] ?? '';

  return MarketChatAttachment(
    number,
    ['$name ×${row['number'] ?? row['quantity'] ?? 1}', '#$number'].join(' · '),
  );
}

/// From a trade: the Host already gave the counterparty's chat reference.
Future<void> messageTradeCounterparty(
  BuildContext sheet,
  MarketplaceController c,
  MarketRow trade,
) async {
  if (ChatWindowScope.disabledReason(sheet) != null) return;
  final chat = c.tradeChat, reference = trade['counterpartyChat'];
  if (chat == null || reference is! String) return;
  final opened = await chat.openCounterparty(reference);
  if (!sheet.mounted) return;
  if (!opened) {
    ScaffoldMessenger.maybeOf(sheet)?.showOnly(
      starBridgeTimedSnackBar(
        tone: ActionTone.danger,
        content: Text(_entryText(sheet, '暂时打不开会话，请稍后再试。')),
      ),
    );
    return;
  }
  await Navigator.of(sheet).maybePop();
  if (!chat.unified && sheet.mounted) {
    await ChatWindowScope.open(sheet, const OpenChatWindowIntent(trade: true));
  }
}

/// From an order: the Host looks the seller up by order number.
Future<void> contactOrderOwner(
  BuildContext context,
  MarketplaceController c,
  MarketRow order,
) async {
  if (ChatWindowScope.disabledReason(context) != null) return;
  final chat = c.tradeChat, number = order['orderNumber'];
  if (chat == null || number is! String) return;
  final opened = await chat.openOrder(
    number,
    attach: tradeChatAttachment(order),
  );
  if (!context.mounted) return;
  if (!opened) {
    ScaffoldMessenger.maybeOf(context)?.showOnly(
      starBridgeTimedSnackBar(
        tone: ActionTone.danger,
        content: Text(_entryText(context, '暂时打不开会话，请稍后再试。')),
      ),
    );
    return;
  }
  await Navigator.of(context).maybePop();
  if (!chat.unified && context.mounted) {
    await ChatWindowScope.open(
      context,
      const OpenChatWindowIntent(trade: true),
    );
  }
}

String tradeChatEntryText(BuildContext context, String key) =>
    ChatWindowScope.disabledReason(context) ?? _entryText(context, key);

String _entryText(BuildContext context, String key) {
  final values = tradeChatEntryCopy[key];
  if (values == null) return chatText(context, key);
  final locale = Localizations.localeOf(context);
  return locale.languageCode != 'zh'
      ? values[2]
      : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? values[1]
      : values[0];
}
