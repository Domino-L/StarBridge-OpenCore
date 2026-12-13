import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// Thin collection bar for the category sidebar and compact directory.
/// While refreshing with reduced motion it paints a still split instead.
class AchievementCollectionProgress extends StatelessWidget {
  const AchievementCollectionProgress({
    required this.fraction,
    required this.refreshing,
    this.barKey,
    super.key,
  });
  final double fraction;
  final bool refreshing;

  /// Sits on the painted bar itself, where tests read its value.
  final Key? barKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final background = colors.textSecondary.withValues(alpha: .2);
    return refreshing && resolveStarBridgeInteraction(context).reduceMotion
        ? Container(
            key: barKey,
            height: 3,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              gradient: LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                colors: [colors.accent, background],
                stops: [fraction, fraction],
              ),
            ),
          )
        : LinearProgressIndicator(
            key: barKey,
            value: fraction,
            minHeight: 3,
            borderRadius: BorderRadius.circular(3),
            color: colors.accent,
            backgroundColor: background,
          );
  }
}
