import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app_composition.dart';

import '../../design_system/appearance/appearance_scope.dart';
import '../../features/direct_messages/direct_messages_contract.dart';
import '../../features/marketplace/marketplace_chat_controller.dart';
import '../../features/marketplace/marketplace_port.dart';
import '../../features/marketplace/marketplace_trade_chat_view.dart';
import '../../features/onboarding/connection_mode_port.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/trade_chat_slot.dart';

({BridgeMarketplacePort? tradeChatPort, MarketplaceChatController? tradeChat})
composeTradeChat(
  BridgeClientSession? session,
  ConnectionModeControl? connectionMode,
  ValueChanged<Conversation> openConversation,
) {
  if (session == null) return (tradeChatPort: null, tradeChat: null);
  final port = BridgeMarketplacePort(session, connectionMode);
  if (!session.hostCapabilities.contains('directMessages.core')) {
    return (tradeChatPort: port, tradeChat: MarketplaceChatController(port));
  }
  final chat = MarketplaceChatController(
    port,
    onUnifiedOpen: (row, attachment) {
      final reference = row['ref'], name = row['name'], state = row['state'];
      if (reference is! String || name is! String || state is! String) {
        return false;
      }
      final order = row['orderNumber'];
      openConversation(
        Conversation(
          reference,
          name,
          '',
          DateTime.now(),
          0,
          state,
          conversationKey: row['conversationKey'] as String?,
          orderContext:
              order is String &&
                  order.isNotEmpty &&
                  attachment?.orderNumber == order
              ? DirectOrderContext(order, attachment!.label)
              : null,
        ),
      );
      return true;
    },
  );
  return (tradeChatPort: port, tradeChat: chat);
}

/// 0.7.2 G9: offers 交易消息 to the messages page (and any page below).
Widget withTradeChat(MarketplaceChatController? chat, Widget child) =>
    chat == null
    ? child
    : chat.unified
    ? UnifiedDirectOrderSlot(open: chat.openOrderDetail, child: child)
    : TradeChatSlot(
        unread: chat.unreadValue,
        requests: chat.requests,
        build: (context, header, avatar) => HolidayColorExempt(
          child: MarketplaceTradeChatView(
            chat,
            header: header,
            avatar: avatar,
            recentOrders: chat.recentOrders,
          ),
        ),
        child: child,
      );

void openComposedConversation(AppComposition composition, Conversation target) {
  final open = composition.openMessagesWindow;
  if (open != null) {
    unawaited(open(target));
  }
}
