import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../app/localization/app_strings.dart';

/// One-time tip under the points capsule (D205 ④): shown the first time a
/// balance appears on this device, gone once dismissed or the capsule is
/// opened.
class PointsIntroTip extends StatelessWidget {
  const PointsIntroTip({
    required this.link,
    required this.onDismiss,
    super.key,
  });

  final LayerLink link;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    return UnconstrainedBox(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: link,
        targetAnchor: Alignment.bottomCenter,
        followerAnchor: Alignment.topCenter,
        offset: const Offset(0, 8),
        showWhenUnlinked: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Material(
            key: const Key('top-points-intro'),
            color: tokens.surfaces.chrome.fill,
            elevation: 6,
            shape: RoundedRectangleBorder(
              borderRadius: tokens.shape.medium,
              side: BorderSide(
                color: tokens.colors.accent.withValues(alpha: 0.5),
                width: tokens.stroke.hairline,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                tokens.space.md,
                tokens.space.sm + 2,
                tokens.space.xs,
                tokens.space.xs,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      strings.text('points.intro.body'),
                      style: text.bodySmall,
                    ),
                  ),
                  SizedBox(width: tokens.space.xs),
                  StarBridgeActionButton(
                    controlKey: const ValueKey('top-points-intro-dismiss'),
                    kind: StarBridgeActionKind.quiet,
                    onActivate: (_) => onDismiss(),
                    child: Text(strings.text('points.intro.dismiss')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
