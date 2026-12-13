import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_art.dart';
import 'points_shop_buy.dart';
import 'points_shop_card.dart';
import 'points_shop_controller.dart';
import '../../app/localization/app_strings.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';
import '../../design_system/components/starbridge_truncated_text.dart';

/// The one featured item: preview fills the block, name, tier, price and a
/// single action sit on the art (D210 principle 1).
class PointsShopHero extends StatelessWidget {
  const PointsShopHero({
    required this.item,
    required this.state,
    required this.height,
    required this.onRedeem,
    required this.onUse,
    this.bundleDiscount,
    this.now = DateTime.now,
    super.key,
  });

  final PointsCatalogItem item;
  final PointsCardState state;
  final double height;
  final DateTime Function() now;
  final ValueChanged<InteractionSource> onRedeem;
  final ValueChanged<InteractionSource> onUse;
  final int? bundleDiscount;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final presentation = pointsItemPresentations[item.id]!;
    final look = presentation.localize(AppStrings.of(context));
    final owned = pointsOwnedLike(state.status);
    final tier = pointsTierColor(
      presentation.tier,
      accent: tokens.colors.accent,
      muted: tokens.colors.textSecondary,
    );
    final compact = height < 300;
    return PointsHoverFrame(
      key: ValueKey('points-hero-${item.id}'),
      height: height,
      edge: owned ? null : tier,
      builder: (hover) => Stack(
        fit: StackFit.expand,
        children: [
          _HeroArt(item: item, hover: hover, muted: owned),
          // Faint accent wash behind the modules, drawn here (no screenshot).
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.55, -0.1),
                  radius: 0.9,
                  colors: [
                    tier.withValues(alpha: owned ? 0.04 : 0.12),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          // A low fade keeps the name and price legible without a panel.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                stops: const [0, 0.45, 0.7],
                colors: [
                  Colors.black.withValues(alpha: 0.82),
                  Colors.black.withValues(alpha: 0.35),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(compact ? tokens.space.lg : 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    PointsTag(shopText(context, 'featured'), color: tier),
                    SizedBox(width: tokens.space.sm),
                    Text(
                      pointsShelfTitle(context, item.kind),
                      style: text.labelLarge?.copyWith(
                        color: Colors.white.withValues(alpha: 0.75),
                      ),
                    ),
                    if (state.showsDiscount(item)) ...[
                      const Spacer(),
                      PointsDiscountBadge(
                        item: item,
                        bundleDiscount: bundleDiscount,
                      ),
                    ],
                    if (owned) ...[
                      SizedBox(width: tokens.space.sm),
                      PointsTag(
                        shopText(context, 'owned'),
                        color: tokens.colors.success,
                        solid: true,
                      ),
                    ],
                  ],
                ),
                const Spacer(),
                // D216: name and intro on the left, price and the action at
                // the bottom-right; no panel behind the text.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      flex: 2,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            look.name,
                            style:
                                (compact
                                        ? text.headlineMedium
                                        : text.displaySmall)
                                    ?.copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 2,
                                      shadows: const [Shadow(blurRadius: 12)],
                                    ),
                          ),
                          SizedBox(height: tokens.space.xs),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: StarBridgeTruncatedText(
                              look.blurb,
                              maxLines: 2,
                              style: text.bodyLarge?.copyWith(
                                color: Colors.white.withValues(alpha: 0.8),
                                height: 1.45,
                                shadows: const [Shadow(blurRadius: 10)],
                              ),
                            ),
                          ),
                          PointsPurchaseStatus(item: item, state: state),
                        ],
                      ),
                    ),
                    SizedBox(width: tokens.space.lg),
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: PointsPurchaseActions(
                          item: item,
                          state: state,
                          showOfferTiming: true,
                          now: now,
                          button: PointsBuyButton(
                            item: item,
                            state: state,
                            useLabel: look.useLabel,
                            onRedeem: onRedeem,
                            onUse: onUse,
                            size: compact ? 52 : 60,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The hero-sized render when there is one (`<id>.hero`) and it loads, else
/// the card art.
class _HeroArt extends StatelessWidget {
  const _HeroArt({
    required this.item,
    required this.hover,
    required this.muted,
  });

  final PointsCatalogItem item;
  final bool hover, muted;

  @override
  Widget build(BuildContext context) {
    final hero = PointsShopArt.resolve('${item.id}.hero');
    if (hero == null) {
      return PointsItemArt(item: item, zoom: hover ? 1.04 : 1, muted: muted);
    }
    return ClipRect(
      child: AnimatedScale(
        scale: hover ? 1.03 : 1,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        child: Opacity(
          opacity: muted ? 0.55 : 1,
          child: Image(
            image: hero,
            fit: BoxFit.cover,
            alignment: Alignment.centerRight,
            width: double.infinity,
            height: double.infinity,
            filterQuality: FilterQuality.medium,
            // Private hero renders are missing from source builds; the frame
            // around already scales and dims.
            errorBuilder: (_, _, _) => PointsItemArt(item: item),
          ),
        ),
      ),
    );
  }
}
