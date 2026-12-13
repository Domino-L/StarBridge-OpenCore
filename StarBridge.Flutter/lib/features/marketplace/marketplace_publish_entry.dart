import 'dart:async';

import 'package:flutter/material.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import 'marketplace_controller.dart';
import 'marketplace_copy.dart';
import 'marketplace_listing_errors.dart';
import 'marketplace_listing_editor.dart';
import 'marketplace_listing_duplicate.dart';
import 'marketplace_listing_publish.dart';
import 'marketplace_listings_controller.dart';
import 'marketplace_port.dart';
import 'marketplace_recovery.dart';
import 'marketplace_trade_feedback.dart';
import 'marketplace_trade_profile.dart';
import 'marketplace_details.dart';
import 'marketplace_widgets.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';

/// Hall quick actions on one of my listings (hover drawer): 'edit' opens the
/// listing editor, 'visibility' hides (after a confirm) or relists it, and
/// 'copy' opens the publish wizard on step 3 with its content.
Future<void> openMarketListingAction(
  BuildContext context,
  MarketplaceController market,
  MarketRow row,
  String action,
) async {
  final listings = market.listings;
  if (listings == null) return;
  if (action == 'copy') {
    if (!listingCanCopy(row, market.fullOrders)) return;
    final revision = market.contextRevision;
    final draft = await duplicateListing(row, market.fullOrders);
    if (!context.mounted || revision != market.contextRevision) return;
    return openMarketPublish(context, market, draft: draft);
  }
  final visible = row['visible'] == true;
  if (action == 'visibility' && visible) {
    final ok = await tradeMotionDialog<bool>(
      context,
      barrierDismissible: true,
      (ctx) => AlertDialog(
        title: Text(marketText(ctx, 'drawerHideTitle')),
        content: Text(marketText(ctx, 'drawerHideBody')),
        actions: [
          marketTextAction(
            key: const ValueKey('drawer-hide-cancel'),
            onPressed: () => dismissStarBridgeDialog<bool>(
              ctx,
              source: StarBridgeActivationOrigin.sourceOf(ctx),
              result: false,
            ),
            child: Text(marketText(ctx, 'drawerCancel')),
          ),
          marketButtonAction(
            key: const ValueKey('drawer-hide-confirm'),
            FilledButton(
              onPressed: () => dismissStarBridgeDialog<bool>(
                ctx,
                source: StarBridgeActivationOrigin.sourceOf(ctx),
                result: true,
              ),
              child: Text(marketText(ctx, 'drawerHide')),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  if (action == 'edit') {
    await editListing(context, listings, row);
  } else if (action == 'visibility') {
      final done = await listings.write('visibility', {'id': row['id'], 'visible': !visible}, seed: row);
      if (!done && context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showOnly(
          starBridgeTimedSnackBar(
            // A reported error is a clear failure; without one it may be unknown.
            tone: listings.error == null ? ActionTone.info : ActionTone.danger,
            content: Text(
              listings.error == null
                  ? marketText(context, 'unavailable')
                  : listingErrorText(context, listings.errorCode, listings.error!),
            ),
            action: listings.writeUncertain
                ? SnackBarAction(
                    label: recoveryText(context, '再查一次'),
                    onPressed: market.openMyListings,
                  )
                : marketplaceNeedsLogin(listings.errorCode) && market.login != null
                ? SnackBarAction(
                    label: recoveryText(context, listings.errorCode == 'marketplace.reauthorize_required' ? '重新授权' : '登录'),
                    onPressed: () => market.login!(context),
                  )
                : null,
          ),
        );
      }
  }
}

Future<void> openMarketPublish(BuildContext context, MarketplaceController market,
    {MarketRow? item, String side = 'sell', ListingDraft? draft}) async {
  final listings = market.listings;
  if (listings == null) return;
  final revision = market.contextRevision;
  unawaited(listings.prepare());
  // Made once: the dialog route may call its builder again.
  final opened = draft ?? ListingDraft(item: item ?? const {}, side: side);
  await tradeMotionDialog<void>(context, (_) => ListingPublishDialog(listings,
      opened,
      manageListings: market.openMyListings,
      initialStep: item == null && draft == null ? 0 : 2,
      initialError: draft != null && draft.side == 'barter' && draft.wanted.isEmpty
          ? '没有读到想要的物品，请重新选择' : null,
      editProfile: market.profileEditedInClient ? null : () async {
        final profile = await editTradeProfile(context, market);
        if (!context.mounted || market.contextRevision != revision || profile == null) return;
        listings.applyTradeProfile(profile, marketTradeTime(context, profile));
      }));
}
