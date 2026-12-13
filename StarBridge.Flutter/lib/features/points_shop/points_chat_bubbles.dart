import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import '../chat_bubble_appearance/chat_bubble_equipment.dart';
import '../common/chat_bubble_skins.dart';
import '../direct_messages/chat_message_bubble.dart';
import 'points_shop_buy.dart';
import 'points_shop_card.dart';
import 'points_shop_controller.dart';
import 'points_shop_dialog_shape.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

class PointsChatBubbleCard extends StatelessWidget {
  const PointsChatBubbleCard({
    required this.item,
    required this.state,
    required this.width,
    required this.catalog,
    required this.onRedeem,
    required this.onEquip,
    this.fill = false,
    super.key,
  });

  final PointsCatalogItem item;
  final PointsCardState state;
  final double width;
  final PointsCatalog catalog;
  final ValueChanged<InteractionSource> onRedeem;
  final VoidCallback onEquip;

  /// Stretch to the row's height with price and action on the bottom edge,
  /// so a shelf row never shows cards of different lengths.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final equipment = ChatBubbleEquipmentScope.maybeOf(context);
    return ListenableBuilder(
      listenable: equipment ?? const _NoEquipment(),
      builder: (context, _) => _card(context, equipment),
    );
  }

  Widget _card(BuildContext context, ChatBubbleEquipment? equipment) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final look = PointsItemPresentation.forItem(item, strings);
    final owned = pointsOwnedLike(state.status);
    final equipped = equipment?.selection.itemId == item.id;
    final animated = item.motion == 'animated';
    final bundle = catalog.bundleFor(item.id);
    final visorNames = <String>{
      for (final id in catalog.bundles[bundle] ?? const <String>[])
        if (id.startsWith('visor.'))
          if (pointsItemPresentations[id.replaceFirst('-legacy', '-v2')]
              case final visor?)
            pointsText(strings, visor.name)
          else
            id,
    };
    return PointsHoverFrame(
      key: ValueKey('points-card-${item.id}'),
      width: width,
      builder: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('points-bubble-preview-${item.id}'),
            onTap: () => unawaited(_preview(context, look.name)),
            child: _chatWindow(context),
          ),
          _grow(
            Padding(
              padding: EdgeInsets.all(tokens.space.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: tokens.space.xs,
                children: [
                  Text(
                    look.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Wrap(
                    spacing: tokens.space.xs,
                    runSpacing: tokens.space.xs,
                    children: [
                      PointsTag(
                        shopText(
                          context,
                          animated ? 'bubbleAnimated' : 'bubbleStatic',
                        ),
                        color: tokens.colors.textSecondary,
                      ),
                      if (state.showsDiscount(item))
                        PointsDiscountBadge(
                          item: item,
                          bundleDiscount: catalog.bundleDiscount,
                        ),
                    ],
                  ),
                  if (visorNames.isNotEmpty)
                    Text(
                      shopText(context, 'bundleVisor', {
                        'name': visorNames.join(' / '),
                      }),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (fill) const Spacer(),
                  // D388: status on its own line; price and action sit right.
                  PointsPurchaseStatus(item: item, state: state, onArt: false),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (!owned)
                        Flexible(
                          flex: 3,
                          child: PointsPurchaseActions(
                            inline: true,
                            item: item,
                            state: state,
                            button: PointsBuyButton(
                              item: item,
                              state: state,
                              useLabel: look.useLabel,
                              onRedeem: onRedeem,
                              onUse: (_) {},
                            ),
                          ),
                        )
                      else if (equipment?.canEquip == true)
                        StarBridgeActionButton(
                          controlKey: ValueKey('points-use-${item.id}'),
                          onActivate: equipped || equipment!.busy
                              ? null
                              : (_) => onEquip(),
                          child: Text(
                            shopText(
                              context,
                              equipped ? 'bubbleEquipped' : 'equipBubble',
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _grow(Widget child) => fill ? Expanded(child: child) : child;

  /// D388: the preview sits on a dimmed chat-window ground, so the bubble
  /// reads as a product on display rather than floating on the card.
  Widget _chatWindow(BuildContext context) {
    final tokens = context.tokens;
    final ground = tokens.surfaces.ground.fill;
    return DecoratedBox(
      key: ValueKey('points-bubble-window-${item.id}'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(ground, tokens.colors.accent, 0.06)!,
            Color.lerp(ground, Colors.black, 0.3)!,
          ],
        ),
        border: Border(
          bottom: BorderSide(
            color: tokens.colors.textPrimary.withValues(alpha: 0.08),
          ),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          tokens.space.sm,
          tokens.space.sm,
          tokens.space.sm,
          tokens.space.md,
        ),
        child: PointsChatBubblePreview(itemId: item.id),
      ),
    );
  }

  Future<void> _preview(BuildContext context, String name) =>
      showStarBridgeDialog<void>(
        context,
        source: InteractionSource.pointer,
        builder: (context) => AlertDialog(
          key: const ValueKey('points-bubble-preview-dialog'),
          shape: pointsDialogShape(context),
          title: Text(name),
          content: SizedBox(
            width: 360,
            child: PointsChatBubblePreview(itemId: item.id, animate: true),
          ),
          actions: [
            StarBridgeActionButton(
              onActivate: (source) =>
                  dismissStarBridgeDialog(context, source: source),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
          ],
        ),
      );
}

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

class _NoEquipment implements Listenable {
  const _NoEquipment();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
