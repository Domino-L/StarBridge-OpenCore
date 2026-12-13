import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'home_live_data.dart';
import 'home_shelf_data.dart';

/// 我的: favourite ships (420 wide picture cards) and game time (300). Game
/// time is the account total, else this PC's record and says so; an
/// SCM-only account has no account total yet.
HomeShelfData? homePersonalShelf(
  BuildContext context, {
  required HomeLiveData data,
  required bool compact,
}) {
  if (data.favoriteShips == null && data.playtime == null) return null;
  void open(String route) =>
      Actions.maybeInvoke(context, OpenDestinationIntent(route));
  return HomeShelfData(
    id: HomeShelfId.personal,
    cardWidth: 300,
    onOpenAll: () => open('/profile'),
    cards: [
      for (final ship
          in data.favoriteShips?.value ?? const <HomeFavoriteShip>[])
        HomeShelfCard(
          id: 'ship-${ship.id}',
          width: 420,
          onOpen: () => open('/profile'),
          builder: (_) => HomeFavoriteShipCard(ship: ship, compact: compact),
        ),
      if (data.playtime != null)
        HomeShelfCard(
          id: 'playtime',
          onOpen: () => open('/settings/account'),
          builder: (_) => HomePlaytimeCard(
            playtime: data.playtime!.value,
            compact: compact,
          ),
        ),
    ],
  );
}

class HomeFavoriteShipCard extends StatelessWidget {
  const HomeFavoriteShipCard({
    required this.ship,
    required this.compact,
    super.key,
  });

  final HomeFavoriteShip ship;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final shade = tokens.surfaces.ground.fill;
    final fallback = ColoredBox(color: tokens.domainColors.ship.soft);
    final label = TextStyle(
      fontSize: compact ? 12 : 13,
      color: tokens.colors.textPrimary,
      shadows: [Shadow(color: shade, blurRadius: 6)],
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (ship.asset.isEmpty)
          fallback
        else
          Image.asset(
            ship.asset,
            key: Key('home-ship-image-${ship.id}'),
            fit: BoxFit.cover,
            cacheWidth: 840,
            errorBuilder: (_, _, _) => fallback,
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [.55, 1],
              colors: [shade.withValues(alpha: 0), shade.withValues(alpha: .9)],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.all(compact ? 14 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppStrings.of(context).text('home.personal.ship'),
                style: label,
              ),
              const Spacer(),
              Text(
                ship.name(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: label.copyWith(
                  fontSize: compact ? 16 : 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class HomePlaytimeCard extends StatelessWidget {
  const HomePlaytimeCard({
    required this.playtime,
    required this.compact,
    super.key,
  });

  final HomePlaytime? playtime;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final small = TextStyle(
      fontSize: compact ? 12 : 13,
      color: colors.textSecondary,
    );
    final value = playtime;
    return Padding(
      padding: EdgeInsets.all(compact ? 14 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.text('home.personal.playtime'), style: small),
          SizedBox(height: compact ? 14 : 20),
          if (value == null)
            Text(
              strings.text('home.personal.noPlaytime'),
              key: const Key('home-playtime-empty'),
              style: TextStyle(
                fontSize: compact ? 14 : 16,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            )
          else ...[
            Text(
              homeGroupedNumber(value.hours),
              key: const Key('home-playtime-hours'),
              maxLines: 1,
              style: TextStyle(
                fontSize: compact ? 40 : 46,
                fontWeight: FontWeight.w800,
                height: 1.05,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${strings.text('home.personal.hoursUnit')} · '
              '${strings.text(value.account ? 'home.personal.account' : 'home.personal.thisPc')}',
              key: const Key('home-playtime-source'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
          ],
        ],
      ),
    );
  }
}
