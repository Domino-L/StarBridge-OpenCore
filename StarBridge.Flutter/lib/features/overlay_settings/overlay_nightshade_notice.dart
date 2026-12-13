import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'overlay_workspace_appearance_table.dart';

/// 0.7.4 one-time line for the users whose earlier 夜影 was switched to the new
/// 夜影 (effects spec 12, user 11-22 "3要"). In the client, never in the game.
class OverlayNightShadowNotice extends StatelessWidget {
  const OverlayNightShadowNotice({
    required this.onClose,
    required this.onOpenAppearanceCenter,
    this.appearanceId = 'NightShadow',
    super.key,
  });

  final String appearanceId;
  final VoidCallback onClose;
  final VoidCallback onOpenAppearanceCenter;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final isVerdict = appearanceId == 'Verdict';
    final noticeId = isVerdict ? 'verdict' : 'nightshade';
    final noticeKey = overlayAppearancesById[appearanceId]?.noticeKey;
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.space.sm),
      child: Material(
        key: Key('overlay-$noticeId-notice'),
        color: tokens.surfaces.floating.fill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: Theme.of(context).colorScheme.primary),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            tokens.space.md,
            tokens.space.xs,
            tokens.space.xs,
            tokens.space.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  strings.text(
                    noticeKey ?? 'overlay.workspace.nightShadowNotice',
                  ),
                ),
              ),
              StarBridgeActionButton(
                key: Key('overlay-$noticeId-notice-open'),
                kind: StarBridgeActionKind.quiet,
                onActivate: (_) => onOpenAppearanceCenter(),
                child: Text(
                  strings.text('overlay.workspace.nightShadowNotice.open'),
                ),
              ),
              StarBridgeActionButton(
                key: Key('overlay-$noticeId-notice-close'),
                kind: StarBridgeActionKind.quiet,
                onActivate: (_) => onClose(),
                child: Text(
                  strings.text('overlay.workspace.nightShadowNotice.close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
