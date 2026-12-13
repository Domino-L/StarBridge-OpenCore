import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/icons/points_coin_mark.dart';
import 'points_shop_dialog_shape.dart';
import '../../app/localization/app_strings.dart';
import 'points_shop_models.dart';
import 'points_shop_controller.dart';
import 'points_shop_presentation.dart';

/// Confirm before spending. Resolves true only on the confirm button.
Future<bool> showPointsRedeemConfirm(
  BuildContext context, {
  required PointsCatalogItem item,
  required int price,
  required int balance,
  int? slotNumber,
  int? previousPrice,
  InteractionSource? source,
  PointsShopController? controller,
}) async {
  if (item.hasNegativePrice || price < 0) return false;
  final result = await showStarBridgeDialog<bool>(
    context,
    source: source,
    autofocusFallback: false,
    builder: (context) {
      Widget confirm() => PointsRedeemConfirm(
        item: item,
        price: price,
        balance: balance,
        slotNumber: slotNumber,
        previousPrice: previousPrice,
        controller: controller,
      );
      return controller == null
          ? confirm()
          : ListenableBuilder(
              listenable: controller,
              builder: (context, _) => confirm(),
            );
    },
  );
  return result ?? false;
}

class PointsRedeemConfirm extends StatelessWidget {
  const PointsRedeemConfirm({
    required this.item,
    required this.price,
    required this.balance,
    this.slotNumber,
    this.previousPrice,
    this.controller,
    super.key,
  });

  final PointsCatalogItem item;
  final int price, balance;
  final int? slotNumber, previousPrice;
  final PointsShopController? controller;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final look = PointsItemPresentation.forItem(item, AppStrings.of(context));
    final secondary = text.bodyMedium?.copyWith(
      color: tokens.colors.textSecondary,
    );
    Widget row(String label, String value, {bool strong = false}) => Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.space.xxs),
      child: Row(
        children: [
          Expanded(child: Text(label, style: secondary)),
          if (label == shopText(context, 'price'))
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: PointsCoinMark(size: 14, color: tokens.colors.accent),
            ),
          Text(
            value,
            style: text.bodyMedium?.copyWith(
              fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
    final discounted = item.isDiscounted && price == item.price;
    return AlertDialog(
      shape: pointsDialogShape(context),
      key: const ValueKey('points-redeem-confirm'),
      title: Text(
        previousPrice != null
            ? shopText(context, 'changedQuestion')
            : shopText(context, 'confirm', {'name': look.name}),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400, minWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (controller != null && !controller!.canRedeem)
              Text(shopText(context, 'notLive')),
            if (previousPrice != null)
              Padding(
                padding: EdgeInsets.only(bottom: tokens.space.sm),
                child: Text(
                  shopText(context, 'changedDetail', {
                    'name': look.name,
                    'old': formatPoints(previousPrice!),
                    'value': formatPoints(price),
                  }),
                  style: text.bodyMedium?.copyWith(
                    color: tokens.colors.warning,
                  ),
                ),
              ),
            if (slotNumber != null)
              row(
                shopText(context, 'slotNumber'),
                shopText(context, 'nthSlot', {'value': slotNumber}),
              ),
            if (discounted && price > 0)
              Padding(
                padding: EdgeInsets.symmetric(vertical: tokens.space.xxs),
                child: Text(
                  shopText(context, 'discountConfirm', {
                    'price': formatPoints(price),
                    'regular': formatPoints(item.regularPrice!),
                  }),
                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              )
            else
              row(
                shopText(context, 'price'),
                formatPoints(price),
                strong: true,
              ),
            row(shopText(context, 'currentBalance'), formatPoints(balance)),
            row(
              shopText(context, 'remainingBalance'),
              formatPoints(balance - price),
              strong: true,
            ),
            SizedBox(height: tokens.space.sm),
            Text(
              shopText(
                context,
                discounted && price == 0
                    ? 'limitedZeroConfirm'
                    : 'nonrefundable',
              ),
              style: secondary,
            ),
            if (item.id == 'visor.verdict-v2')
              Padding(
                padding: EdgeInsets.only(top: tokens.space.xxs),
                child: Text(
                  shopText(context, 'legacyVerdict'),
                  style: secondary,
                ),
              ),
          ],
        ),
      ),
      actions: [
        StarBridgeActionButton(
          controlKey: const ValueKey('points-redeem-cancel'),
          kind: StarBridgeActionKind.quiet,
          autofocus: true,
          onActivate: (source) =>
              dismissStarBridgeDialog(context, source: source, result: false),
          child: Text(shopText(context, 'cancel')),
        ),
        StarBridgeActionButton(
          controlKey: const ValueKey('points-redeem-confirm-action'),
          kind: StarBridgeActionKind.primary,
          onActivate: controller != null && !controller!.canRedeem
              ? null
              : (source) {
                  if (controller != null && !controller!.canRedeem) return;
                  dismissStarBridgeDialog(
                    context,
                    source: source,
                    result: true,
                  );
                },
          child: Text(
            shopText(context, 'redeemPoints', {'value': formatPoints(price)}),
          ),
        ),
      ],
    );
  }
}

/// Words shown after a redemption attempt (snack bar / inline notice).
String pointsRedeemMessage(
  AppStrings strings,
  PointsRedeemOutcome outcome, {
  required String name,
  int? missing,
}) => switch (outcome) {
  PointsRedeemed() => pointsText(strings, 'redeemed', {'name': name}),
  PointsRedeemUnreachable(:final notLive) => pointsText(
    strings,
    notLive ? 'notLive' : 'unconfirmed',
  ),
  PointsRedeemRejected(:final code) => switch (code) {
    PointsRedeemCode.insufficient =>
      missing == null
          ? pointsText(strings, 'insufficient')
          : pointsText(strings, 'missing', {'value': formatPoints(missing)}),
    PointsRedeemCode.priceChanged => pointsText(strings, 'priceChanged'),
    PointsRedeemCode.alreadyOwned => pointsText(strings, 'alreadyOwned', {
      'name': name,
    }),
    PointsRedeemCode.limitReached => pointsText(strings, 'limitReached'),
    PointsRedeemCode.backfillPending ||
    PointsRedeemCode.giftUnavailable => pointsText(strings, 'retryLater'),
  },
};
