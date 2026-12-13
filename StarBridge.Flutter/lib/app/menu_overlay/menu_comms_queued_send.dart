import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/direct_messages/direct_messages_module.dart';
import 'menu_comms_identity.dart';
import 'menu_comms_identity_state.dart';
import 'menu_comms_state.dart';

mixin MenuCommsQueuedSend on MenuCommsState, MenuCommsIdentityState {
  @protected
  void republishIfVisible() {
    if (shown) emit(currentView);
  }

  @protected
  bool mayRead(bool silent) {
    if (signedOut) {
      emit(menuRestrictedView('identity_unavailable', account?.call()));
      return false;
    }
    if (authorizationExpired) {
      expire();
      return false;
    }
    // A missing target remains visible until the user backs out.
    return !silent || currentView['reason'] != 'notFound';
  }

  /// The read has just revalidated this conversation's send permission.
  @protected
  bool sendQueuedDraft(Conversation selected) {
    if (signedOut || authorizationExpired || selectedRow?.ref != selected.ref) {
      return false;
    }
    final draft = draftFor(selected);
    if (draft == null || !draft.queued) return false;
    if (!canSend || !permissionFresh) {
      draft.rejectQueue();
      emit(currentView);
      return false;
    }
    draft.cancelQueue();
    unawaited(sendDraft(selected, draft, identityEpoch));
    return true;
  }
}
