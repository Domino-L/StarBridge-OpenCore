import 'package:flutter/material.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'game_telemetry_copy.dart';

/// Home borrows the Host decision and keeps no dismissal state.
class GameTelemetryHomeNotice extends StatelessWidget {
  const GameTelemetryHomeNotice({
    required this.onShowHow,
    required this.onClose,
    super.key,
  });

  final VoidCallback onShowHow;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = GameTelemetryCopy.of(Localizations.localeOf(context));
    final theme = Theme.of(context).textTheme;
    return Container(
      key: const Key('home-telemetry-notice'),
      padding: EdgeInsets.fromLTRB(t.space.md, t.space.sm, t.space.xs, t.space.sm),
      decoration: BoxDecoration(
        color: t.surfaces.panel.fill,
        border: Border.all(color: t.surfaces.panel.border),
        borderRadius: BorderRadius.circular(t.shape.radiusMedium),
      ),
      child: Row(
        children: [
          StarBridgeIcon(StarBridgeIconSemantic.connected, size: 20, color: t.colors.accent),
          SizedBox(width: t.space.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(s.homeTitle, style: theme.titleSmall),
                SizedBox(height: t.space.xxs),
                Text(s.homeBody, style: theme.bodySmall?.copyWith(color: t.colors.textSecondary)),
              ],
            ),
          ),
          SizedBox(width: t.space.md),
          StarBridgeActionButton(
            onActivate: (_) => onShowHow(),
            child: Text(s.showHow),
          ),
          SizedBox(width: t.space.xs),
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            semanticLabel: s.close,
            onActivate: (_) => onClose(),
            child: StarBridgeIcon(
              StarBridgeIconSemantic.windowClose,
              size: 16,
              color: t.colors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
