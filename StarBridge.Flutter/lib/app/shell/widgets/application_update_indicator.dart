import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../design_system/icons/icon_semantic.dart';
import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/interaction/starbridge_action_row.dart';
import '../../../design_system/interaction/starbridge_tooltip.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../localization/app_strings.dart';

/// Top-bar "update available" mark. Same shape as the game recognition
/// notice, in the accent colour (information, not a warning). Shown while a
/// newer version is available and not being installed in the background;
/// it cannot be dismissed and disappears once the update is installed.
class ApplicationUpdateIndicator extends StatelessWidget {
  const ApplicationUpdateIndicator({
    required this.version,
    required this.onOpen,
    this.compact = false,
    super.key,
  });

  /// The available version, or null while there is nothing to show.
  final ValueListenable<String?> version;
  final VoidCallback onOpen;
  final bool compact;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: version,
    builder: (context, value, _) {
      if (value == null) return const SizedBox.shrink();
      final strings = AppStrings.of(context);
      final color = context.tokens.colors.accent;
      final label = strings.text('shell.update.available');
      final tooltip = strings
          .text('shell.update.tooltip')
          .replaceAll('{version}', value);
      return StarBridgeTooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: StarBridgeActionRow(
          controlKey: const Key('application-update-indicator'),
          inheritContentStyle: true,
          onActivate: (_, _) => onOpen(),
          semanticLabel: '$label · $tooltip',
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  StarBridgeIcon(
                    StarBridgeIconSemantic.refresh,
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
