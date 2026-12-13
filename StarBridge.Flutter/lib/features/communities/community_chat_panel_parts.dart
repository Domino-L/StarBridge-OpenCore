export 'community_chat_receipt_renewal.dart';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'community_chat_controller.dart';
import 'community_chat_copy.dart';
import 'community_chat_port.dart';
import 'community_preset_port.dart';

/// Asks before leaving a chat with an unsent draft. True means leave.
Future<bool?> showCommunityChatLeaveDialog(
  BuildContext context, {
  required InteractionSource source,
  required void Function(StarBridgeDialogRoute<bool>) onRouteCreated,
}) => showStarBridgeDialog<bool>(
  context,
  source: source,
  barrierDismissible: false,
  onRouteCreated: onRouteCreated,
  builder: (context) => StarBridgeAlertDialog(
    title: communityChatText(context, 'leaveTitle'),
    message: communityChatText(context, 'leaveBody'),
    actions: [
      StarBridgeDialogAction.close(
        label: communityChatText(context, 'stay'),
        result: false,
      ),
      StarBridgeDialogAction(
        label: communityChatText(context, 'leave'),
        kind: StarBridgeActionKind.danger,
        onActivate: (source) => dismissStarBridgeDialog<bool>(
          context,
          source: source,
          result: true,
        ),
      ),
    ],
  ),
);

/// A warning line above or below the conversation, with an optional retry.
class CommunityChatNotice extends StatelessWidget {
  const CommunityChatNotice(
    this.copyKey, {
    this.retry,
    this.quiet = false,
    super.key,
  });

  final String copyKey;
  final VoidCallback? retry;

  /// A background action (the read status) failed: small grey text, not
  /// the warning colour, since nothing the user wrote is at risk.
  final bool quiet;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(
          child: Text(
            communityChatText(context, copyKey),
            style: quiet
                ? Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: context.tokens.colors.textDisabled)
                : TextStyle(color: context.tokens.colors.warning),
          ),
        ),
        if (retry != null)
          StarBridgeActionButton(
            controlKey: ValueKey('community-chat-notice-$copyKey'),
            kind: StarBridgeActionKind.quiet,
            onActivate: (_) => retry!(),
            child: Text(communityChatText(context, 'retry')),
          ),
      ],
    ),
  );
}

/// The attached overlay profile of the draft and the "share profile" entry.
class CommunityChatDraftAttachmentBar extends StatelessWidget {
  const CommunityChatDraftAttachmentBar({
    required this.model,
    required this.port,
    required this.onShare,
    super.key,
  });
  final CommunityChatController model;
  final CommunityChatPort port;
  final ValueChanged<InteractionSource> onShare;

  @override
  Widget build(BuildContext context) {
    String t(String key) => communityChatText(context, key);
    final attachment = model.draftAttachment;
    final presets =
        port is CommunityPresetPort &&
        (port as CommunityPresetPort).communityPresetsAvailable;
    if (attachment == null && !presets) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (attachment != null)
          ListTile(
            dense: true,
            title: Text(attachment['title'] as String? ?? t('preset')),
            subtitle: Text(t('preset')),
            trailing: StarBridgeIconAction(
              onActivate: model.sending
                  ? null
                  : (_) => model.setDraftAttachment(null),
              label: t('removeAttachment'),
              icon: const StandardIcon(StandardIconSemantic.close),
            ),
          ),
        if (presets)
          Align(
            alignment: Alignment.centerLeft,
            child: StarBridgeActionButton(
              kind: StarBridgeActionKind.quiet,
              onActivate: model.canSubmit ? onShare : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const StandardIcon(StandardIconSemantic.attachFile, size: 16),
                  const SizedBox(width: 8),
                  Text(t('sharePreset')),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
