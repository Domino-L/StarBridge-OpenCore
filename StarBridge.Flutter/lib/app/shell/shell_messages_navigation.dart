import '../routing/chat_window_entry.dart';
import '../composition/social_window_actions.dart' show Conversation;
import '../social_windows/social_window_binding.dart';
import 'desktop_windows.dart';

/// Preserve targeted conversation and group opens in the detached window.
class ShellMessagesNavigation {
  ShellMessagesNavigation({
    required this.onOpeningFailed,
    required this.mounted,
    required this.window,
    required this.openInbox,
    required this.available,
  });

  final void Function() onOpeningFailed;
  final bool Function() mounted;
  final SocialWindowBinding? Function() window;
  final Future<bool> Function() openInbox;
  final bool Function() available;

  Future<void> openConversation(Conversation target) async {
    if (!mounted() || !available()) return;
    if (!shellDesktopWindows || await window()?.open(target: target) != true) {
      if (mounted()) onOpeningFailed();
    }
  }

  Future<void> open(OpenChatWindowIntent intent) async {
    if (!mounted() || !available()) return;
    if (intent.target != null) return openConversation(intent.target!);
    if (intent.group != null) {
      if (!await openGroup(intent.group) && mounted()) onOpeningFailed();
      return;
    }
    if (intent.trade) {
      final binding = window();
      if (!shellDesktopWindows ||
          binding == null ||
          !await binding.open(
            trade: true,
            tradeReference: intent.tradeReference,
          )) {
        if (mounted()) onOpeningFailed();
      }
      return;
    }
    await openInbox();
  }

  Future<bool> openReminder(String? reference) async {
    if (!available() || !shellDesktopWindows) return false;
    final messages = window();
    if (messages == null) return false;
    Conversation? target;
    if (reference != null) {
      try {
        final rows = await messages.messages.directory();
        if (!mounted()) return true;
        target = rows
            .where(
              (row) => row.ref == reference || row.conversationKey == reference,
            )
            .firstOrNull;
      } catch (_) {
        // Keep the inbox available if this target cannot be resolved.
      }
    }
    return mounted() && available() && await messages.open(target: target);
  }

  Future<bool> openGroup(String? key) async =>
      available() &&
      shellDesktopWindows &&
      mounted() &&
      await window()?.open(groupTarget: key, group: true) == true;
}
