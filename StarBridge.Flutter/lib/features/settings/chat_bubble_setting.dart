import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../chat_bubble_appearance/chat_bubble_equipment.dart';
import '../common/chat_bubble_skins.dart';
import '../points_shop/points_chat_bubbles.dart';
import '../points_shop/points_shop_presentation.dart';

class ChatBubbleSetting extends StatelessWidget {
  const ChatBubbleSetting({super.key});

  @override
  Widget build(BuildContext context) {
    final equipment = ChatBubbleEquipmentScope.maybeOf(context);
    if (equipment == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: equipment,
      builder: (context, _) => equipment.canEquip
          ? _BubbleChoices(
              key: ValueKey((equipment, equipment.revision)),
              equipment: equipment,
            )
          : const SizedBox.shrink(),
    );
  }
}

class _BubbleChoices extends StatefulWidget {
  const _BubbleChoices({required this.equipment, super.key});

  final ChatBubbleEquipment equipment;

  @override
  State<_BubbleChoices> createState() => _BubbleChoicesState();
}

class _BubbleChoicesState extends State<_BubbleChoices> {
  late Future<List<String>> _owned = widget.equipment.readOwnedIds();

  Future<void> _refresh() async {
    if (!mounted) return;
    setState(() => _owned = widget.equipment.readOwnedIds());
    await _owned;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return FutureBuilder(
      future: _owned,
      builder: (context, snapshot) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: tokens.space.xs,
        children: [
          Divider(height: tokens.space.lg),
          Text(
            shopText(context, 'chatBubble'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          _choice(context, null),
          for (final id in snapshot.data ?? const <String>[])
            if (resolveChatBubbleSkin(id, context) != null)
              _choice(context, id),
        ],
      ),
    );
  }

  Widget _choice(BuildContext context, String? id) {
    final equipment = widget.equipment;
    final selected = equipment.selection.itemId == id;
    final strings = AppStrings.of(context);
    final presentation = pointsItemPresentations[id];
    final label = presentation == null
        ? shopText(context, 'bubbleDefault')
        : pointsText(strings, presentation.name);
    return StarBridgeActionRow(
      controlKey: ValueKey('chat-bubble-setting-${id ?? 'default'}'),
      semanticLabel: label,
      semanticSelected: selected,
      onActivate: selected || equipment.busy
          ? null
          : (_, _) => unawaited(
              equipPointsChatBubble(
                context,
                equipment,
                id,
                refreshOwned: _refresh,
              ),
            ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              selected
                  ? '$label · ${shopText(context, 'bubbleEquipped')}'
                  : label,
            ),
          ),
          Flexible(child: PointsChatBubblePreview(itemId: id, single: true)),
        ],
      ),
    );
  }
}
