import 'menu_overlay_locale.dart';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../features/common/chat_bubble_skins.dart';
import '../../features/direct_messages/chat_message_bubble.dart';
import 'menu_inline_avatar.dart';

class MenuChatHeader extends StatelessWidget {
  const MenuChatHeader({
    super.key,
    required this.title,
    this.subtitle = '',
    this.portrait,
    this.trailing,
  });
  final String title, subtitle;
  final Widget? portrait, trailing;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: context.tokens.surfaces.raised.fill,
      border: Border(
        bottom: BorderSide(color: context.tokens.surfaces.panel.border),
      ),
    ),
    child: Row(
      children: [
        if (portrait != null) ...[portrait!, const SizedBox(width: 10)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle.isNotEmpty)
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

bool menuChatCompact(BuildContext context, double width) =>
    width / MediaQuery.textScalerOf(context).scale(1) < 380;

/// Keep the client's chat anatomy. Only a genuinely narrow reading column
/// drops portraits; names, time, content and actions remain available.
class MenuChatMessage extends StatelessWidget {
  const MenuChatMessage({
    super.key,
    required this.incoming,
    required this.sender,
    required this.time,
    required this.child,
    this.portrait,
    this.bubbleItem,
    this.sentAt,
  });
  final bool incoming;
  final String sender, time;
  final Widget child;
  final Widget? portrait;

  /// D394: an equipped bubble item, drawn static (no motion in the menu).
  final String? bubbleItem;
  final DateTime? sentAt;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ChatMessageBubble(
      legacyLayout: true,
      sentAt: sentAt,
      skin: switch (bubbleItem) {
        final String id => resolveChatBubbleSkin(id, context),
        null => null,
      },
      incoming: incoming,
      sender: sender,
      time: time,
      compact: menuChatCompact(context, constraints.maxWidth),
      avatarWidget: portrait ?? MenuInlineAvatar(name: sender),
      child: child,
    ),
  );
}

/// Same trailing send placement as the in-app composers, at every width.
class MenuChatSendBar extends StatelessWidget {
  const MenuChatSendBar({
    super.key,
    required this.length,
    required this.sendKey,
    required this.onSend,
    this.leading,
    this.maxLength = 1000,
  });
  final int length;
  final int maxLength;
  final Key sendKey;
  final VoidCallback? onSend;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ?leading,
              Text(
                '$length/$maxLength',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                menuText(context, 'menu.overlay.comms.enterHint'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        StarBridgeActionButton(
          kind: StarBridgeActionKind.primary,
          controlKey: sendKey,
          onActivate: onSend == null ? null : (_) => onSend!(),
          nativeStyle: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          ),
          child: Text(menuText(context, 'menu.overlay.comms.send')),
        ),
      ],
    ),
  );
}
