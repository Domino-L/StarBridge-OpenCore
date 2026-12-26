import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../design_system/icons/points_coin_mark.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../points_shop/points_scope.dart';
import '../points_shop/points_shop_models.dart';
import '../points_shop/points_shop_presentation.dart';

// The shell installs its destination action below the root navigator.
// Carry that same guarded action into the picker and management routes.
WidgetBuilder wallpaperDialogBuilder(
  BuildContext origin,
  WidgetBuilder builder,
) {
  final action = Actions.maybeFind<OpenDestinationIntent>(
    origin,
    intent: const OpenDestinationIntent(pointsShopRoute),
  );
  if (action == null) return builder;
  return (context) => Actions(
    actions: {OpenDestinationIntent: action},
    child: builder(context),
  );
}

typedef WallpaperOffers = Map<String, PointsCatalogItem>;

// Index only the sets the shop can display. Ownership always comes from
// readUnlocks, even for a zero-price set or an item marked owned in the shop.
WallpaperOffers wallpaperOffers(PointsCatalog catalog) {
  final offers = <String, PointsCatalogItem>{};
  for (final item in catalog.items) {
    if (item.kind != PointsItemKind.background ||
        item.isDefault ||
        pointsRetiredItems.contains(item.id) ||
        !pointsItemPresentations.containsKey(item.id)) {
      continue;
    }
    for (final id in item.wallpapers) {
      final previous = offers[id];
      if (previous == null ||
          (item.price != null &&
              (previous.price == null || item.price! < previous.price!))) {
        offers[id] = item;
      }
    }
  }
  return offers;
}

/// One catalog read per available shop, independent of download polling.
class WallpaperShopBuilder extends StatefulWidget {
  const WallpaperShopBuilder({required this.builder, super.key});
  final Widget Function(BuildContext, WallpaperOffers?) builder;

  @override
  State<WallpaperShopBuilder> createState() => _WallpaperShopBuilderState();
}

class _WallpaperShopBuilderState extends State<WallpaperShopBuilder> {
  Future<PointsCatalog?> Function()? _reader;
  Future<PointsCatalog?>? _pending;
  Listenable? _balance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final balance = PointsScope.maybeOf(context)?.balance.state;
    if (balance != _balance) {
      _balance?.removeListener(_refresh);
      _balance = balance?..addListener(_refresh);
      _reader = null;
      _pending = null;
    }
    _refresh();
  }

  void _refresh() {
    final reader = pointsShopAvailable(context)
        ? context.getInheritedWidgetOfExactType<PointsScope>()?.readCatalog
        : null;
    if (_reader == reader) return;
    setState(() {
      _reader = reader;
      _pending = reader == null ? null : Future.sync(reader);
    });
  }

  @override
  void dispose() {
    _balance?.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PointsCatalog?>(
    future: _pending,
    builder: (context, snapshot) {
      final catalog = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      return widget.builder(
        context,
        catalog == null ? null : wallpaperOffers(catalog),
      );
    },
  );
}

bool canOpenWallpaperShop(BuildContext context) {
  const intent = OpenDestinationIntent(pointsShopRoute);
  return pointsShopAvailable(context) &&
      Actions.maybeFind<OpenDestinationIntent>(
            context,
            intent: intent,
          )?.isEnabled(intent) ==
          true;
}

void openWallpaperShop(
  BuildContext context,
  InteractionSource source,
  String? item,
) {
  if (!canOpenWallpaperShop(context)) return;
  final route = ModalRoute.of(context);
  if (route is StarBridgeDialogRoute && route.isCurrent) {
    dismissStarBridgeDialog(context, source: source);
  }
  openPointsShop(context, focusItemId: item);
}

class WallpaperShopGroup extends StatelessWidget {
  const WallpaperShopGroup({
    required this.item,
    required this.titleKey,
    required this.catalogAvailable,
    required this.owned,
    required this.showOwned,
    required this.child,
    this.status,
    this.expand,
    super.key,
  });

  final PointsCatalogItem? item;
  final String? titleKey;
  final bool catalogAvailable;
  final bool owned, showOwned;
  final Widget child;
  final Widget? expand, status;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final offer = item;
    final description = offer != null
        ? PointsItemPresentation.forItem(offer, strings).name
        : strings.text(
            titleKey ??
                (catalogAvailable
                    ? 'profile.wallpaper.unavailable'
                    : 'profile.wallpaper.redeem'),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Every header row is one control tall, so groups with and without
        // a shop button keep the same rhythm.
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: tokens.density.controlHeight),
          child: Wrap(
            spacing: tokens.space.md,
            runSpacing: tokens.space.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(description, style: Theme.of(context).textTheme.titleMedium),
              if (showOwned) Text(strings.text('points.shop.owned')),
              if (!owned && offer?.price != null)
                Semantics(
                  label:
                      "${formatPoints(offer!.price!)} ${strings.text('points.shop.pointsUnit')}",
                  excludeSemantics: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PointsCoinMark(
                        size: tokens.icons.medium,
                        color: tokens.colors.accent,
                      ),
                      SizedBox(width: tokens.space.xxs),
                      Text(formatPoints(offer.price!)),
                    ],
                  ),
                ),
              ?expand,
              if (!owned && (offer != null || !catalogAvailable))
                PointsShopAvailabilityBuilder(
                  builder: (context, available) {
                    if (!available || !canOpenWallpaperShop(context)) {
                      return const SizedBox.shrink();
                    }
                    return StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      controlKey: Key(
                        'profile-wallpaper-shop-${offer?.id ?? 'catalog'}',
                      ),
                      onActivate: (source) =>
                          openWallpaperShop(context, source, offer?.id),
                      child: Text(strings.text('profile.wallpaper.goToShop')),
                    );
                  },
                ),
            ],
          ),
        ),
        ?status,
        SizedBox(height: tokens.space.xs),
        child,
      ],
    );
  }
}
