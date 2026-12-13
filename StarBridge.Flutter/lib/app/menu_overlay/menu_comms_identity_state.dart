import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/account/account_models.dart';
import '../../features/direct_messages/direct_messages_module.dart';
import 'menu_comms_identity.dart';
import 'menu_comms_state.dart';

/// Same-account refusal keeps the conversation; loss and sign-out clear it
/// (0.7.4 TODO 29 step 2b).
mixin MenuCommsIdentityState on MenuCommsState {
  @protected
  bool get authorizationExpired =>
      account?.call().sessionState ==
      AccountSessionState.reauthorizationRequired;
  @protected
  bool get queueingSend =>
      identityRefused && !authorizationExpired && !signedOut;
  @protected
  bool get signedOut =>
      account?.call().sessionState == AccountSessionState.signedOut;

  /// R1 P1-1: an expired projection cannot prove whose content is shown, so
  /// it clears; R1 P2 b: and it says why at once instead of staying loading.
  @protected
  void expire() {
    clearIdentity();
    if (shown) {
      emit(menuRestrictedView('identity_unavailable', account?.call()));
    }
  }

  @protected
  void refuseIdentity() {
    identityRefused = true;
    readEpoch++;
    reading = supplementing = receipting = false;
    readFeedback = null;
    canSend = false;
    permissionAt = null;
    receipts.clear();
    if (shown) {
      emit(
        currentView['state'] == 'ready'
            ? currentView
            : menuRestrictedView('identity_unavailable', account?.call()),
      );
    }
  }

  @protected
  void clearIdentity() {
    identityRefused = false;
    identityEpoch++;
    ownPhoto.clear();
    historyPages.clear();
    drafts.clear();
    clearView();
  }

  @protected
  void onInvalidation(DirectMessageInvalidation event) {
    if (isDisposed) return;
    if (event == DirectMessageInvalidation.identityRefused) {
      refuseIdentity();
      return;
    }
    clearIdentity();
    if (!shown) return;
    // Identity loss waits for the regular poll rather than reading immediately.
    if (event == DirectMessageInvalidation.identityLost) {
      emit(menuRestrictedView('identity_unavailable', account?.call()));
    } else {
      unawaited(readNow());
    }
  }

  // Display-only updates must not invalidate command refs or clear drafts.
  @protected
  void followAccount() {
    if (isDisposed) return;
    if (signedOut) {
      clearIdentity();
      if (shown) {
        emit(menuRestrictedView('identity_unavailable', account?.call()));
      }
    } else if (authorizationExpired) {
      expire();
    } else if (shown) {
      emit(menuRestrictedFollow(currentView, account?.call()));
    }
  }
}
