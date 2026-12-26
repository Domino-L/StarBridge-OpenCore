import 'package:flutter/material.dart';

import '../../design_system/icons/avionics_icon.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/slanted_border.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_background_art.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

const _ingameFiles = [
  ('visor.nightfall-signal', 'NightfallSignal'),
  ('visor.verdict-v2', 'Verdict'),
  ('visor.nightshade-v2', 'NightShadow'),
];

/// Shipped artwork for known catalog items.
abstract final class PointsShopArt {
  /// Shop renders from the official visor renderer.
  static final builtIn = <String, ImageProvider>{
    'visor.nightfall-signal.ingame': AssetImage(
      'assets/overlay-appearances/NightfallSignal-ingame.jpg',
    ),
    'visor.verdict-v2.ingame': AssetImage(
      'assets/overlay-appearances/Verdict-ingame.jpg',
    ),
    'visor.nightshade-v2.ingame': AssetImage(
      'assets/overlay-appearances/NightShadow-ingame.jpg',
    ),
    // D1167: close-ups cut at native size from the same in-game renders.
    for (final (id, file) in _ingameFiles)
      for (final part in ['rally', 'events', 'members', 'chat'])
        '$id.ingame.$part': AssetImage(
          'assets/overlay-appearances/$file-ingame-$part.jpg',
        ),
    // Private card render; falls back to Visor.png.
    'visor.verdict-v2': AssetImage(
      'assets/overlay-appearances/Verdict-card.png',
    ),
    // D341: private media (D311 card render); falls back to Visor.png.
    'visor.nightshade-v2': AssetImage(
      'assets/overlay-appearances/NightShadow-card.png',
    ),
    // D368: the default visor's opening, drawn by the real renderer on a
    // plain cold-blue ground (public; shown on its appearance card).
    'visor.default.hero': AssetImage(
      'assets/points-shop/visor-hero-opening.png',
    ),
    // Private opening frame; falls back to the card render.
    'visor.verdict-v2.hero': AssetImage(
      'assets/overlay-appearances/Verdict-hero-opening.png',
    ),
    // D340: private media (not in source builds or the open export); the
    // hero falls back to the card art when it fails to load.
    'visor.nightshade-v2.hero': AssetImage(
      'assets/overlay-appearances/NightShadow-key-visual.png',
    ),
    // Private media, same sizes and fallbacks as NightShadow.
    'visor.nightfall-signal': AssetImage(
      'assets/overlay-appearances/NightfallSignal-card.png',
    ),
    'visor.nightfall-signal.hero': AssetImage(
      'assets/overlay-appearances/NightfallSignal-key-visual.png',
    ),
  };

  /// Shown when a private render is missing (source builds, open export).
  static const fallback = <String, ImageProvider>{
    'visor.verdict-v2': AssetImage('assets/overlay-appearances/Visor.png'),
    'visor.nightshade-v2': AssetImage('assets/overlay-appearances/Visor.png'),
    'visor.nightfall-signal': AssetImage(
      'assets/overlay-appearances/Visor.png',
    ),
  };

  /// Small cards that show the key visual, centred (D377).
  static const keyVisualCards = {
    // build125: Verdict's card render is the bare visor modules; its small
    // card shows the opening frame like the hero does.
    'visor.verdict-v2',
    'visor.nightshade-v2',
    'visor.nightfall-signal',
  };

  /// Nightfall Signal's in-game frame also shows its music bar (D1075).
  static bool playsMusic(String itemId) => itemId == 'visor.nightfall-signal';

  static ImageProvider? resolve(String itemId) => builtIn[itemId];
}

// Shipped profile wallpapers without a corner logo. Ship media under
// assets/ships is optional local data (not in source builds), so slots use
// the client's own ship glyph instead.
const _showcaseWallpaper = 'assets/profile-wallpapers/sc-4k-exterior-3.jpg';

/// Item preview in its real setting: the visor over a game scene, the
/// showcase on a profile wallpaper, the celebration card mid-hold.
class PointsItemArt extends StatelessWidget {
  const PointsItemArt({
    required this.item,
    this.total,
    this.zoom = 1,
    this.muted = false,
    super.key,
  });

  final PointsCatalogItem item;
  final int? total;
  final double zoom;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    // D377: NightShadow's small card uses its key visual, centred.
    final promo = PointsShopArt.keyVisualCards.contains(item.id)
        ? PointsShopArt.resolve('${item.id}.hero')
        : null;
    final image = promo ?? PointsShopArt.resolve(item.id);
    final art = switch (item.kind) {
      // Missing private media steps down: key visual, card render, then the
      // public stand-in.
      PointsItemKind.visor when image != null => _cover(image, [
        if (promo != null) ?PointsShopArt.resolve(item.id),
        ?PointsShopArt.fallback[item.id],
      ], promo == null ? const Alignment(0, -0.2) : Alignment.center),
      PointsItemKind.slot => _ShowcaseArt(
        filled: total ?? 0,
        max: item.max ?? 5,
        achievements: item.id == achievementShowcaseSlotItemId,
      ),
      PointsItemKind.background => PointsBackgroundArt(item: item),
      PointsItemKind.celebration => const _CelebrationArt(),
      _ => const _EmptyArt(),
    };
    return ClipRect(
      child: AnimatedScale(
        scale: zoom,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        child: ColorFiltered(
          colorFilter: muted
              ? const ColorFilter.matrix(_dimmed)
              : const ColorFilter.mode(Colors.transparent, BlendMode.dst),
          child: art,
        ),
      ),
    );
  }

  static Widget _cover(
    ImageProvider image, [
    List<ImageProvider> fallbacks = const [],
    Alignment alignment = const Alignment(0, -0.2),
  ]) => Image(
    image: image,
    fit: BoxFit.cover,
    alignment: alignment,
    width: double.infinity,
    height: double.infinity,
    filterQuality: FilterQuality.medium,
    errorBuilder: (_, _, _) => fallbacks.isEmpty
        ? const _EmptyArt()
        : _cover(fallbacks.first, fallbacks.sublist(1)),
  );

  // 55% saturation, 70% brightness: owned items step back.
  static const _dimmed = <double>[
    0.48, 0.15, 0.02, 0, 0, //
    0.06, 0.57, 0.02, 0, 0, //
    0.06, 0.15, 0.44, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}

class _ShowcaseArt extends StatelessWidget {
  const _ShowcaseArt({
    required this.filled,
    required this.max,
    required this.achievements,
  });

  final int filled, max;
  final bool achievements;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          _showcaseWallpaper,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const _EmptyArt(),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.15),
                Colors.black.withValues(alpha: 0.65),
              ],
            ),
          ),
        ),
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 10,
              children: [
                for (var i = 0; i < max; i++)
                  Container(
                    width: 66,
                    height: 92,
                    decoration: ShapeDecoration(
                      color: i < filled
                          ? null
                          : Colors.black.withValues(alpha: 0.45),
                      shape: SlantedBorder(
                        side: BorderSide(
                          color: i == filled
                              ? tokens.colors.accent
                              : Colors.white.withValues(
                                  alpha: i < filled ? 0.55 : 0.22,
                                ),
                          width: i == filled ? 1.6 : 1,
                        ),
                      ),
                      gradient: i < filled
                          ? LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                tokens.colors.accent.withValues(alpha: 0.32),
                                tokens.colors.accent.withValues(alpha: 0.06),
                              ],
                            )
                          : null,
                    ),
                    alignment: Alignment.center,
                    child: i < filled
                        ? achievements
                              ? StarBridgeIcon(
                                  StarBridgeIconSemantic.achievement,
                                  size: context.tokens.icons.large,
                                  color: context.tokens.colors.textPrimary,
                                )
                              : const AvionicsIcon(
                                  'Menu.ship',
                                  size: 30,
                                  color: Colors.white,
                                )
                        : i == filled
                        ? StarBridgeIcon(
                            StarBridgeIconSemantic.add,
                            color: tokens.colors.accent,
                            size: 22,
                          )
                        : null,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CelebrationArt extends StatelessWidget {
  const _CelebrationArt();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final accent = tokens.colors.accent;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/profile-wallpapers/formation-flight.jpg',
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => ColoredBox(
            key: const Key('celebration-flat-background'),
            color: tokens.surfaces.ground.fill,
          ),
        ),
        ColoredBox(color: Colors.black.withValues(alpha: 0.55)),
        Center(
          child: Container(
            width: 220,
            height: 112,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: 0.16),
                  Colors.white.withValues(alpha: 0.04),
                  accent.withValues(alpha: 0.18),
                ],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.25),
                  blurRadius: 24,
                ),
              ],
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  shopText(context, 'achieved'),
                  style: TextStyle(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  shopText(context, 'firstStars'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyArt extends StatelessWidget {
  const _EmptyArt();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return ColoredBox(
      color: tokens.colors.textPrimary.withValues(alpha: 0.03),
      child: Center(
        child: StarBridgeIcon(
          StarBridgeIconSemantic.inventory,
          size: 28,
          color: tokens.colors.textDisabled,
        ),
      ),
    );
  }
}
