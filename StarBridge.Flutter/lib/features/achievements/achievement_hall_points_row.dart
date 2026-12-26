import 'package:flutter/material.dart';

import '../../design_system/icons/points_coin_mark.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'achievement_hall_object.dart';

class AchievementHallPoints extends StatelessWidget {
  const AchievementHallPoints({
    required this.points,
    this.locked = false,
    super.key,
  });

  final int points;
  final bool locked;

  Widget overFrame(Widget frame, AchievementHallPalette palette) {
    const artBadgeInset = AchievementHallObject.borderWidth + 6;
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: palette.pointsArtBadgeFill,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: this,
      ),
    );
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        frame,
        Positioned(bottom: artBadgeInset, left: artBadgeInset, child: badge),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final palette = AchievementHallPalette(light: !tokens.isDark);
    final accent = palette.pointsInk(tokens.colors.accent);
    final ink = locked ? palette.mutedPoints(accent) : accent;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PointsCoinMark(size: 14, color: ink),
        const SizedBox(width: 3),
        Text(
          '$points',
          style: TextStyle(
            color: ink,
            fontFamily: tokens.typography.monoFamily,
            fontFamilyFallback: tokens.typography.monoFallbacks,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
