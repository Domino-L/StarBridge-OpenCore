import 'package:flutter/material.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'tray_quick_panel_copy.dart';

/// The single most important thing right now, picked by the main window with
/// the home page's own ordering. Display-only text: no ids or routes cross
/// into the tray engine; opening it asks the main window to show that item.
@immutable
class TrayNowItem {
  const TrayNowItem({required this.title, this.detail});
  final String title;
  final String? detail;
}

class TrayNowRow extends StatelessWidget {
  const TrayNowRow({required this.item, this.onOpen, super.key});
  final TrayNowItem item;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    return DecoratedBox(
      key: const Key('tray-now'),
      decoration: BoxDecoration(
        color: tokens.colors.accent.withValues(alpha: .12),
        borderRadius: tokens.shape.small,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tokens.space.sm,
          vertical: tokens.space.xs,
        ),
        child: Row(
          children: [
            StarBridgeIcon(
              StarBridgeIconSemantic.operation,
              size: 16,
              color: tokens.colors.accent,
            ),
            SizedBox(width: tokens.space.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (item.detail case final detail?)
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.colors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            if (onOpen != null)
              StarBridgeActionButton(
                controlKey: const Key('tray-now-open'),
                kind: StarBridgeActionKind.quiet,
                onActivate: (_) => onOpen!(),
                child: Text(
                  trayQuickPanelText(context, 'now.open'),
                  style: TextStyle(color: tokens.colors.accent),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
