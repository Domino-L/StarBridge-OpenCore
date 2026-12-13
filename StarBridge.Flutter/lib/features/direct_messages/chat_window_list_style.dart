import 'package:flutter/material.dart';

import '../../design_system/styles/attention_badge_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// Marks the conversation list as the separate chat window's (ChatFlash074):
/// only conversations with new messages are bold, and the unread count is a
/// red pill. Without it (the main window) the list is unchanged.
class ChatWindowListStyle extends InheritedWidget {
  const ChatWindowListStyle({required super.child, super.key});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChatWindowListStyle>() != null;

  @override
  bool updateShouldNotify(ChatWindowListStyle oldWidget) => false;
}

/// The chat window's unread count; nothing at zero.
class ChatWindowUnreadCount extends StatelessWidget {
  const ChatWindowUnreadCount(this.count, {super.key});
  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final tokens = context.tokens;
    return Container(
      key: const ValueKey('chat-window-unread'),
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AttentionBadgePalette.background,
        borderRadius: tokens.shape.pill,
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          color: AttentionBadgePalette.foreground,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }
}
