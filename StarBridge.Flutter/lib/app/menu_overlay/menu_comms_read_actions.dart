import 'package:flutter/foundation.dart';

import '../../features/direct_messages/direct_messages_module.dart';
import 'menu_overlay_text.dart';
import 'menu_comms_state.dart';

mixin MenuCommsReadActions on MenuCommsState {
  @protected
  Future<void> clearLocal(Conversation target, int epoch) async {
    try {
      await archive!.clear('private', target.ref);
      if (!isCurrentRead(epoch)) return;
      historyPages.removeWhere((key, _) => key.$1 == historyIdentity(target));
      emit({
        ...currentView,
        'notice': MenuOverlayText('menu.overlay.comms.localCleared'),
      });
    } on Object {
      if (isCurrentRead(epoch)) {
        emit({
          ...currentView,
          'notice': MenuOverlayText('menu.overlay.comms.clearFailed'),
        });
      }
    }
  }

  @protected
  Future<void> markRead(String ref, int through, int epoch) async {
    receipting = true;
    emit(currentView);
    // Retire this batch even on failure: never loop retries for a visible frame.
    receipts.clear();
    try {
      final receipt = await (port as DirectReadReceiptPort)
          .markRead(ref, through)
          .timeout(const Duration(seconds: 10));
      if (!isCurrentRead(epoch) || selectedRow?.ref != ref) return;
      if (receipt.through < through || receipt.unread < 0) {
        throw const FormatException();
      }
      readRef = ref;
      readThrough = receipt.through;
      readStatus = '';
      for (final entry in targets.entries.toList()) {
        final row = entry.value;
        if (row.ref != ref) continue;
        targets[entry.key] = Conversation(
          row.ref,
          row.name,
          row.preview,
          row.time,
          receipt.unread,
          row.state,
          avatar: row.avatar,
          conversationKey: row.conversationKey,
          gameId: row.gameId,
        );
      }
    } on Object {
      // Receipt failure must not interrupt conversation or claim it was read.
      // A later authenticated poll may issue a new visible receipt token.
    } finally {
      if (isCurrentRead(epoch)) {
        receipting = false;
        emit({...currentView, 'receipts': <String, String>{}});
      }
    }
  }
}
