import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/icons/points_coin_mark.dart';
import '../../design_system/icons/points_sparkle_mark.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/styles/points_shop_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/chat_bubble_flow.dart';
import 'points_background_art.dart';
import 'points_chat_bubbles.dart';
import 'points_shop_art.dart';
import 'points_shop_card.dart';
import 'points_shop_controller.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

class PointsShopBandCard extends StatefulWidget {
  const PointsShopBandCard({
    required this.item,
    required this.name,
    required this.state,
    required this.onOpen,
    super.key,
  });
  final PointsCatalogItem item;
  final String name;
  final PointsCardState state;
  final ValueChanged<InteractionSource> onOpen;

  @override
  State<PointsShopBandCard> createState() => _PointsShopBandCardState();
}

class _PointsShopBandCardState extends State<PointsShopBandCard> {
  bool focused = false;
  // Each card shares one chat clock between its two messages so the chat
  // three-message quota cannot starve other cards. ChatBubbleVisibility
  // drops clipped slots. Reduced motion prevents enrollment and the clock
  // stops its ticker on hidden/inactive (zero animation CPU while hidden).
  ChatBubbleFlowClock? _previewClock;

  @override
  Widget build(BuildContext context) {
    final PointsShopBandCard(:item, :name, :state, :onOpen) = widget;
    final tokens = context.tokens;
    final owned = pointsOwnedLike(state.status);
    final aspect = switch (item.kind) {
      PointsItemKind.visor => 16 / 7,
      PointsItemKind.chatBubble => 4 / 3,
      PointsItemKind.background => 16 / 10,
      _ => 16 / 9,
    };
    final moving = item.motion == 'animated';
    if (item.kind == PointsItemKind.chatBubble && moving) {
      final enabled = ChatBubbleFlowScope.of(context).enabled;
      if (_previewClock?.enabled != enabled) {
        _previewClock = ChatBubbleFlowClock(enabled: enabled);
      }
    } else {
      _previewClock = null;
    }
    final theme = Theme.of(context).textTheme;
    final label = theme.labelMedium?.copyWith(
      color: tokens.colors.textSecondary,
    );
    final title = theme.titleMedium?.copyWith(fontWeight: FontWeight.w700);
    final art = switch (item.kind) {
      PointsItemKind.chatBubble => Padding(
        padding: EdgeInsets.all(tokens.space.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(height: tokens.icons.small + tokens.space.xs),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: moving
                        ? const _AnimatedLabel()
                        : Text(
                            shopText(context, 'static'),
                            style: label,
                            maxLines: 1,
                          ),
                  ),
                ),
                if (state.showsDiscount(item)) PointsDiscountTag(item),
              ],
            ),
            Expanded(
              child: Center(
                child: FittedBox(
                  child: SizedBox(
                    width: 240,
                    child: _previewClock == null
                        ? PointsChatBubblePreview(itemId: item.id)
                        : ChatBubbleFlowScope(
                            clock: _previewClock!,
                            child: PointsChatBubblePreview(
                              itemId: item.id,
                              animate: true,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      PointsItemKind.background => PointsBackgroundArt(item: item),
      _ => PointsItemArt(item: item, total: state.total, muted: owned),
    };
    final enabled = !state.notLive;
    void open() => onOpen(InteractionSource.pointer);
    return Semantics(
      button: true,
      enabled: enabled,
      onTap: enabled ? open : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowFocusHighlight: (v) => setState(() => focused = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onOpen(InteractionSource.keyboard);
              return null;
            },
          ),
        },
        child: GestureDetector(
          key: ValueKey('points-card-${item.id}'),
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? open : null,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: tokens.shape.medium,
              border: focused
                  ? Border.all(color: tokens.colors.accent, width: 2)
                  : null,
            ),
            child: PointsHoverFrame(
              builder: (_) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AspectRatio(
                    aspectRatio: aspect,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        IgnorePointer(
                          child: Opacity(
                            opacity:
                                !enabled ||
                                    owned && item.kind != PointsItemKind.visor
                                ? 0.6
                                : 1,
                            child: art,
                          ),
                        ),
                        if (item.kind != PointsItemKind.chatBubble &&
                            state.showsDiscount(item))
                          Positioned(
                            top: 10,
                            right: 10,
                            child: PointsDiscountTag(item),
                          ),
                      ],
                    ),
                  ),
                  Container(
                    height: 58,
                    color: tokens.surfaces.raised.fill,
                    padding: EdgeInsets.symmetric(horizontal: tokens.space.md),
                    child: LayoutBuilder(
                      builder: (context, box) => Row(
                        spacing: tokens.space.sm,
                        children: [
                          Expanded(
                            child: FittedBox(
                              alignment: AlignmentDirectional.centerStart,
                              fit: BoxFit.scaleDown,
                              child: Text(
                                name,
                                maxLines: 1,
                                softWrap: false,
                                style: title,
                              ),
                            ),
                          ),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: box.maxWidth * .64,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: PointsPriceLine(item, state),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AnimatedLabel extends StatelessWidget {
  const _AnimatedLabel();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final blue = tokens.colors.accent;
    final style = Theme.of(context).textTheme.labelMedium!
        .copyWith(color: blue);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: tokens.space.xxs,
      children: [
        Text(shopText(context, 'animated'), style: style, maxLines: 1),
        PointsSparkleMark(size: style.fontSize!, color: blue),
      ],
    );
  }
}

/// Price as the card's second headline; owned replaces it.
class PointsPriceLine extends StatelessWidget {
  const PointsPriceLine(this.item, this.state, {super.key});
  final PointsCardState state;
  final PointsCatalogItem item;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final primary = tokens.colors.textPrimary;
    final muted = tokens.colors.textSecondary;
    if (pointsOwnedLike(state.status)) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          StandardIcon(
            StandardIconSemantic.checkCircle,
            size: 18,
            color: tokens.colors.success,
          ),
          Text(
            shopText(context, 'owned'),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: tokens.colors.success,
            ),
          ),
        ],
      );
    }
    final price = state.price;
    if (state.notLive || price == null) {
      return Text(
        shopText(
          context,
          state.notLive
              ? 'notLive'
              : switch (state.status) {
                  PointsCardStatus.atLimit => 'atLimit',
                  PointsCardStatus.retryLater =>
                    item.isSlot ? 'backfillSlot' : 'retryLater',
                  _ => 'unavailable',
                },
        ),
        style: TextStyle(color: muted),
      );
    }
    final regular = state.showsDiscount(item) ? item.regularPrice : null;
    final slot = item.isSlot && state.total != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: 6,
      children: [
        PointsCoinMark(size: 20, color: tokens.colors.accent),
        Text(
          formatPoints(price),
          style: TextStyle(
            fontSize: 22,
            height: 1.1,
            fontWeight: FontWeight.w800,
            color: primary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (regular != null)
          Text(
            formatPoints(regular),
            key: const ValueKey('points-offer-strike'),
            style: TextStyle(
              fontSize: 15,
              color: muted,
              decoration: TextDecoration.lineThrough,
              decorationColor: PointsShopPalette.offerRed,
              decorationThickness: 2,
            ),
          ),
        if (slot)
          Text(
            shopText(context, 'nthSlot', {'value': state.total! + 1}),
            style: TextStyle(fontSize: 13, color: muted),
          ),
      ],
    );
  }
}

class PointsDiscountTag extends StatelessWidget {
  const PointsDiscountTag(this.item, {super.key});
  final PointsCatalogItem item;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: PointsShopPalette.offerRed,
        borderRadius: context.tokens.shape.small,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          shopText(
            context,
            item.price == 0 ? 'discountFree' : 'discountPercent',
            {'value': item.discountPercent},
          ),
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: PointsShopPalette.offerInk,
          ),
        ),
      ),
    );
  }
}
