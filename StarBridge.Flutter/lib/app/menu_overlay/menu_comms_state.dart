import 'package:flutter/foundation.dart';

import '../../features/account/account_models.dart';
import '../../features/direct_messages/direct_messages_module.dart';
import '../../platform/window/menu_read_feedback.dart';
import 'menu_account_avatar.dart';
import 'menu_chat_archive.dart';
import 'menu_message_drafts.dart';

/// The menu conversation state shared by MenuCommsSession and its mixins.
/// Separate libraries instead of `part` files (architecture gate); the
/// session supplies the members declared without a body.
mixin MenuCommsState {
  @protected
  DirectMessagesPort get port;
  MenuChatArchive? get archive;
  AccountProjection Function()? get account;
  @protected
  MenuAccountAvatar get ownPhoto;
  @protected
  bool get permissionFresh;
  @protected
  void emit(Map<String, Object?> view);
  @protected
  bool isCurrentRead(int epoch);
  @protected
  void clearView({bool keepDirectory = false});
  @protected
  Future<void> sendDraft(
    Conversation target,
    MenuMessageDraft draft,
    int identity,
  );
  @protected
  Future<void> readNow({bool silent = false});
  @protected
  String historyIdentity(Conversation row);
  @protected
  MenuMessageDraft? draftFor(Conversation target);

  @protected
  bool identityRefused = false, shown = false, isDisposed = false;
  @protected
  bool reading = false, supplementing = false, receipting = false;
  @protected
  bool canSend = false;
  @protected
  MenuReadFeedback? readFeedback;
  @protected
  int readEpoch = 0, identityEpoch = 0, readThrough = 0;
  @protected
  Map<String, Conversation> targets = {};
  @protected
  Conversation? selectedRow;
  @protected
  final drafts = MenuMessageDrafts();
  // Bounded display-only history. Never cache command grants or invitation codes.
  @protected
  final historyPages = <(String, int), Map<String, Object?>>{};
  @protected
  Map<String, Object?> currentView = const {'state': 'idle'};
  @protected
  String? readRef;
  @protected
  String readStatus = '';
  @protected
  final receipts = <String, int>{};
  @protected
  DateTime? permissionAt;
}
