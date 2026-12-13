import 'package:flutter/material.dart';

import '../../features/direct_messages/direct_messages_contract.dart';
import '../../features/friends/friends_module.dart';
import '../localization/app_strings.dart';
import '../shell/chrome/shell_chrome_projection.dart';
import '../shell/social_window_access.dart';

import 'package:flutter/foundation.dart';

/// A window command carries its target without selecting a workspace page.
class OpenChatWindowIntent extends Intent {
  const OpenChatWindowIntent({
    this.target,
    this.group,
    this.trade = false,
    this.tradeReference,
  });
  final Conversation? target;
  final String? group;
  final bool trade;
  final String? tradeReference;
}

/// Shared by the workspace, root dialogs and profile cards. Availability is
/// read again on activation, so an already open menu cannot bypass sign-out.
class ChatWindowScope
    extends InheritedNotifier<ValueListenable<ShellChromeProjection>> {
  const ChatWindowScope({
    ValueListenable<ShellChromeProjection>? chrome,
    this.reasonKey,
    required this.openWindow,
    required super.child,
    super.key,
  }) : super(notifier: chrome);
  final String? reasonKey;
  final Future<void> Function(OpenChatWindowIntent) openWindow;

  @override
  bool updateShouldNotify(ChatWindowScope oldWidget) =>
      super.updateShouldNotify(oldWidget) || reasonKey != oldWidget.reasonKey;

  static ChatWindowScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatWindowScope>();

  static String? disabledReason(BuildContext context) {
    final scope = of(context);
    if (scope == null) return null;
    final key = scope.notifier == null
        ? scope.reasonKey
        : socialWindowDisabledReason('/messages', scope.notifier!.value);
    return key == null ? null : AppStrings.of(context).text(key);
  }

  static Future<void> open(
    BuildContext context, [
    OpenChatWindowIntent intent = const OpenChatWindowIntent(),
  ]) async {
    if (disabledReason(context) != null) return;
    final scope = of(context);
    if (scope != null) {
      await scope.openWindow(intent);
    } else {
      Actions.maybeInvoke(context, intent);
    }
  }
}

Future<void> openFriendChat(BuildContext context, FriendRow row) =>
    ChatWindowScope.open(
      context,
      OpenChatWindowIntent(
        target: Conversation(
          row.chatTargetRef!,
          row.name,
          '',
          row.updatedAt,
          0,
          row.relationship == 'friend' ? 'friend' : 'none',
          avatar: row.avatar,
          gameId: row.gameId,
          conversationKey: row.conversationKey,
        ),
      ),
    );
