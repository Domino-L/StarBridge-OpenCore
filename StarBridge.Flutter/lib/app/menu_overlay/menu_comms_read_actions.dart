import 'dart:async';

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
  bool Function()? get mayPublishReceipt;

  // One selected conversation per lease. Switching it retires the epoch.
  ({String ref, int epoch, int through, bool local})? _pending;
  int _localRevision = 0;

  @protected
  void clearDisplayedUnread(String ref) {
    if (selectedRow?.ref != ref) return;
    _pending = null;
    _localRevision++;
    _setUnread(ref, 0);
    emit(currentView);
  }

  void _setUnread(String ref, int count) {
    selectedRow = selectedRow!.withUnread(count);
    for (final entry in targets.entries.toList()) {
      if (entry.value.ref == ref) {
        targets[entry.key] = entry.value.withUnread(count);
      }
    }
  }

  @protected
  void queueReceipt(String ref, int through, {required bool local}) {
    if (readRef == ref && through <= readThrough) return;
    final old = _pending;
    if (old != null && old.epoch == readEpoch && old.ref == ref) {
      if (old.through > through || old.through == through && old.local) return;
    }
    _pending = (ref: ref, epoch: readEpoch, through: through, local: local);
    drainReceipts();
  }

  @protected
  void drainReceipts({bool transportAvailable = true}) {
    if (reading || receipting) return;
    final next = _pending;
    _pending = null;
    if (next == null ||
        !isCurrentRead(next.epoch) ||
        selectedRow?.ref != next.ref ||
        identityRefused ||
        (permissionAt == null && transportAvailable) ||
        (readRef == next.ref && next.through <= readThrough)) {
      return;
    }
    if (!transportAvailable || mayPublishReceipt?.call() == false) {
      if (next.local) clearDisplayedUnread(next.ref);
      return;
    }
    if (!permissionFresh ||
        port is! DirectReadReceiptPort ||
        !(port as DirectReadReceiptPort).supportsReadReceipts) {
      return;
    }
    unawaited(_markRead(next.ref, next.through, next.epoch));
  }

  Future<void> _markRead(String ref, int through, int epoch) async {
    receipting = true;
    final revision = _localRevision;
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
      // A private click during this request takes precedence over its reply.
      if (revision == _localRevision) _setUnread(ref, receipt.unread);
    } on Object {
      // Receipt failure must not interrupt conversation or claim it was read.
      // A later authenticated poll may issue a new visible receipt token.
    } finally {
      if (isCurrentRead(epoch)) {
        receipting = false;
        emit({...currentView, 'receipts': <String, String>{}});
        drainReceipts();
      }
    }
  }
}
