import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import 'marketplace_chat_controller.dart';
import 'marketplace_trade_chat_copy.dart';

/// Same quiet grey, body-small feedback as the inline draft save notice.
class TradeChatPendingNotice extends StatelessWidget {
  const TradeChatPendingNotice(this.controller, {super.key});
  final MarketplaceChatController controller;

  @override
  Widget build(BuildContext context) {
    if (!controller.pendingDraftsFailed) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Colors.grey);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(chatText(context, '待确认消息读取失败 ·'), style: style),
        StarBridgeActionButton(
          controlKey: const Key('trade-chat-pending-retry'),
          kind: StarBridgeActionKind.quiet,
          hoverFace: false,
          minHeight: 24,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          onActivate: (_) => controller.retryPendingDrafts(),
          child: Text(chatText(context, '重试'), style: style),
        ),
      ],
    );
  }
}
