import 'package:flutter/material.dart';

import '../../localization/app_strings.dart';
import '../../../design_system/icons/icon_semantic.dart';
import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/interaction/starbridge_icon_action.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';

/// One quiet line under the title bar after an automatic rollback, in the same
/// shape as the other shell banners. It never blocks the page below.
class SilentUpdateNoticeCard extends StatelessWidget {
  const SilentUpdateNoticeCard({
    required this.fromVersion,
    required this.toVersion,
    required this.onClose,
    super.key,
  });
  final String fromVersion;
  final String toVersion;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final text = strings
        .text('updates.notice.rollback')
        .replaceAll('{from}', fromVersion)
        .replaceAll('{version}', toVersion);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        key: const Key('silent-update-banner'),
        color: tokens.colors.warningSoft,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.space.lg,
            vertical: tokens.space.xs,
          ),
          child: Row(
            children: [
              StarBridgeIcon(
                StarBridgeIconSemantic.undo,
                size: 18,
                color: tokens.colors.warning,
              ),
              SizedBox(width: tokens.space.xs),
              Expanded(
                child: Text(
                  text,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              SizedBox(width: tokens.space.xs),
              StarBridgeIconAction(
                controlKey: const Key('silent-update-close'),
                label: strings.text('updates.notice.close'),
                onActivate: (_) => onClose(),
                icon: const StarBridgeIcon(
                  StarBridgeIconSemantic.windowClose,
                  size: 18,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
