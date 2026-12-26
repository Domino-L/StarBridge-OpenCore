import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../personal_profile/profile_wallpaper_credit.dart';
import '../personal_profile/profile_wallpaper_decoration.dart';
import 'points_shop_models.dart';

class PointsBackgroundArt extends StatelessWidget {
  const PointsBackgroundArt({required this.item, super.key});
  final PointsCatalogItem item;

  @override
  Widget build(BuildContext context) {
    final ship = item.id.startsWith(shipPackPrefix);
    final covers = item.wallpapers.take(3).toList();
    final tokens = context.tokens;
    if (covers.isEmpty) return ColoredBox(color: tokens.surfaces.raised.fill);
    // Packs can be previewed before download, even without the wallpaper Host.
    Widget image(String id) => Image.asset(
      'assets/profile-wallpapers/thumbs/$id.jpg',
      cacheWidth: 640,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => WallpaperPickerThumbnail(id: id),
    );
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: tokens.space.xs,
            children: [
              Expanded(flex: 2, child: image(covers.first)),
              if (covers.length > 1)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: tokens.space.xs,
                    children: [
                      for (final id in covers.skip(1))
                        Expanded(child: image(id)),
                    ],
                  ),
                ),
            ],
          ),
          if (covers.any(showsWallpaperCredit))
            Positioned(
              top: tokens.space.sm,
              left: tokens.space.sm,
              child: ProfileWallpaperCredit(small: ship),
            ),
        ],
      ),
    );
  }
}
