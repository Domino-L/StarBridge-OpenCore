import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../design_system/icons/icon_semantic.dart';
import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/interaction/starbridge_action_row.dart';
import '../../../design_system/interaction/starbridge_tooltip.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../localization/app_strings.dart';
import '../../runtime/game_recognition_notice.dart';

/// Top-bar game recognition notice (D715 A). Same shape as the sharing
/// status: warning icon, short label (icon only when compact), tooltip with
/// the reason; clicking opens Settings > Account and recognition. Nothing is
/// drawn while there is no notice.
class GameRecognitionIndicator extends StatelessWidget {
  const GameRecognitionIndicator({
    required this.notice,
    required this.onOpen,
    this.compact = false,
    super.key,
  });

  final ValueListenable<GameRecognitionNotice?> notice;
  final VoidCallback onOpen;
  final bool compact;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<GameRecognitionNotice?>(
    valueListenable: notice,
    builder: (context, value, _) {
      if (value == null) return const SizedBox.shrink();
      final strings = AppStrings.of(context);
      final color = context.tokens.colors.warning;
      final label = strings.text(switch (value.kind) {
        GameRecognitionNoticeKind.paused => 'gameLog.notice.paused',
        GameRecognitionNoticeKind.confirmHandle => 'gameLog.notice.confirm',
        GameRecognitionNoticeKind.playtimePaused =>
          'gameLog.notice.playtimePaused',
      });
      final tooltip =
          '${strings.text('gameLog.notice.reason.${value.reason.name}')}'
          ' · ${strings.text('gameLog.notice.open')}';
      return StarBridgeTooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: StarBridgeActionRow(
          controlKey: const Key('game-recognition-indicator'),
          inheritContentStyle: true,
          onActivate: (_, _) => onOpen(),
          semanticLabel: '$label · $tooltip',
          // Same 48 px target and rest look as the old quiet button (D913 A).
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  StarBridgeIcon(
                    StarBridgeIconSemantic.warning,
                    size: 14,
                    color: color,
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: color),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
