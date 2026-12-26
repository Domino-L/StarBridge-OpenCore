import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'personal_profile_wallpaper_catalog.dart';
import 'personal_profile_wallpaper_backdrop.dart';
import 'profile_wallpaper_decoration.dart';
import 'profile_wallpaper_credit.dart';

/// The mini card reads verified files only. Hover never downloads a pack.
class ProfileCardWallpaper extends StatelessWidget {
  const ProfileCardWallpaper({
    required this.id,
    required this.visitor,
    super.key,
  });
  final String? id;
  final bool visitor;
  @override
  Widget build(BuildContext context) {
    final shown = PersonalProfileWallpaperCatalog.cardWallpaperId(id);
    if (PersonalProfileWallpaperCatalog.resolve(shown).hasImage) {
      return PersonalProfileWallpaperBackdrop(
        wallpaperId: shown,
        quietFailure: true,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        WallpaperPickerThumbnail(id: shown, visitor: visitor),
        if (showsWallpaperCredit(shown))
          Positioned(
            top: context.tokens.space.xs,
            left: context.tokens.space.xs,
            child: const ProfileWallpaperCredit(small: true),
          ),
      ],
    );
  }
}
