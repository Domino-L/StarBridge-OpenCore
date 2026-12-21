import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import '../chat_bubble_appearance/chat_bubble_equipment.dart';
import '../common/chat_bubble_skins.dart';
import '../direct_messages/chat_message_bubble.dart';
import 'points_shop_presentation.dart';

class PointsChatBubblePreview extends StatelessWidget {
  const PointsChatBubblePreview({
    required this.itemId,
    this.animate = false,
    this.single = false,
    super.key,
  });

  final String? itemId;
  final bool animate, single;

  @override
  Widget build(BuildContext context) {
    final id = itemId;
    final skin = id == null ? null : resolveChatBubbleSkin(id, context);
    final messages = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!single)
          ChatMessageBubble(
            incoming: true,
            sender: shopText(context, 'bubblePreviewFriend'),
            time: '10:24',
            compact: true,
            privateConversation: true,
            skin: skin,
            child: Text(shopText(context, 'bubblePreviewIncoming')),
          ),
        ChatMessageBubble(
          incoming: false,
          sender: '',
          time: '10:25',
          compact: true,
          privateConversation: true,
          continued: single,
          skin: skin,
          child: Text(shopText(context, 'bubblePreviewOutgoing')),
        ),
      ],
    );
    return TickerMode(enabled: animate, child: messages);
  }
}

Future<void> equipPointsChatBubble(
  BuildContext context,
  ChatBubbleEquipment equipment,
  String? itemId, {
  required Future<void> Function() refreshOwned,
}) async {
  final outcome = await equipment.equip(itemId);
  if (!context.mounted) return;
  final key = switch (outcome) {
    ChatBubbleEquipResult.notOwned => 'bubbleNotOwned',
    ChatBubbleEquipResult.unknownItem => 'bubbleUnknown',
    ChatBubbleEquipResult.unavailable => 'bubbleUnavailable',
    ChatBubbleEquipResult.equipped || ChatBubbleEquipResult.superseded => null,
  };
  if (key != null && ScaffoldMessenger.maybeOf(context) != null) {
    showStarBridgeSnackBar(
      context,
      SnackBar(content: Text(shopText(context, key))),
    );
  }
  if (outcome == ChatBubbleEquipResult.notOwned) await refreshOwned();
}
