import 'package:flutter/material.dart';

import '../../design_system/styles/points_redeem_success_palette.dart';
import 'points_redeem_success_effect.dart';

/// 夜影's own still look for places that show it without its private key
/// visual: the redeem effect's final frame (black ground, red cut-corner
/// edge) with the name. Never the visor's picture (user 11-27: the visor
/// look on a 夜影 card misleads).
class PointsNightshadeStill extends StatelessWidget {
  const PointsNightshadeStill({required this.name, super.key});

  final String name;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: PointsRedeemSuccessPainter(
      effect: PointsRedeemSuccessEffect.nightshade,
      progress: 1,
      scheme: Theme.of(context).colorScheme,
    ),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(PointsRedeemSuccessPainter.margin + 16),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            name,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineLarge?.copyWith(
              fontSize: 34,
              fontWeight: FontWeight.w700,
              color: PointsRedeemSuccessPalette.nightWhite,
              letterSpacing: 3,
              shadows: [
                Shadow(
                  color: PointsRedeemSuccessPalette.nightRed.withValues(
                    alpha: 0.68,
                  ),
                  blurRadius: 9,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
