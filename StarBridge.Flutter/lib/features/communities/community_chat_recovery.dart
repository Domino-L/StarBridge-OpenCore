import 'package:flutter/widgets.dart';

import 'communities_module.dart';
import 'community_chat_controller.dart';
import 'community_workspace_view.dart';

/// A chat whose reference lapsed (for example while the relay restarted) can
/// only recover with a new reference; a plain read keeps failing and the
/// regular schedule deliberately skips it (0.7.4 TODO 77). A lapsed receipt
/// alone is renewed by a silent read (as the panel's own renewal does).
bool chatNeedsNewReference(CommunityChatController chat) =>
    chat.invalidated || chat.error == 'refreshRequired';

/// Anything the user would lose if the chat were rebuilt: composer text or
/// attachment (the panel's own discard check), and local messages that are
/// unsent, failed or of uncertain delivery. An automatic recovery never
/// renews the reference then.
bool chatHasDraft(CommunityChatController chat) =>
    chat.draft.isNotEmpty ||
    chat.draftAttachment != null ||
    // Sent bubbles only wait for history to show them (R2 P3).
    chat.localMessages.any((message) => message.state != 'sent') ||
    chat.sendUncertain;

enum ChatRecoveryAction { silentRead, newReference, leaveForUser }

/// What an automatic recovery does with an open chat: a healthy one is read
/// silently; a stuck one gets a new reference, unless the composer holds a
/// draft, then the existing "read again" prompt stays for the user.
ChatRecoveryAction chatRecoveryAction({
  required bool needsNewReference,
  required bool hasDraft,
}) => !needsNewReference
    ? ChatRecoveryAction.silentRead
    : hasDraft
    ? ChatRecoveryAction.leaveForUser
    : ChatRecoveryAction.newReference;

/// TODO 77: the open organization chat after a real interruption (chat
/// section open; wherever the composition turned recovery on). A stuck chat gets a new reference, as leaving and
/// re-entering would, unless something would be lost; otherwise one silent
/// read.
Future<void> rereadOpenOrganizationChat({
  required CommunitiesModule model,
  required CommunityWorkspaceViewState? Function() view,
  required bool Function() mounted,
}) async {
  final shown = view(), key = model.selected?.key;
  final chat = shown?.model.chat;
  // The view must still show the selected organization (R1 P3-1).
  if (shown == null ||
      chat == null ||
      key == null ||
      shown.widget.organizationKey != key ||
      shown.workspaceSection != 'chat') {
    return;
  }
  switch (chatRecoveryAction(
    needsNewReference: chatNeedsNewReference(chat),
    hasDraft: chatHasDraft(chat),
  )) {
    case ChatRecoveryAction.silentRead:
      await chat.refresh(silent: true);
    case ChatRecoveryAction.newReference:
      if (model.writing || shown.model.busy) return;
      final navigation = shown.sectionNavigation;
      await model.refreshCurrentMembership();
      await WidgetsBinding.instance.endOfFrame;
      // A renewed reference resets the workspace to members: the user was
      // reading the chat, so return there (R1 P1-1). Only that reset: if the
      // user moved on meanwhile, stay (R2 P2-1). Then read the chat once,
      // which also covers a reference that did not change.
      final current = view();
      if (!mounted() ||
          current == null ||
          model.selected?.key != key ||
          current.widget.organizationKey != key) {
        return;
      }
      if (identical(current, shown) &&
          current.sectionNavigation == navigation &&
          current.workspaceSection == 'members') {
        await current.selectWorkspaceSection('chat');
      }
      await current.model.chat?.refresh(silent: true);
    case ChatRecoveryAction.leaveForUser:
      break;
  }
}
