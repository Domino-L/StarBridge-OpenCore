import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/account/account_models.dart';
import '../../features/onboarding/connection_mode_controller.dart';

/// STUCK-PATHS-0742 D822: after a sign-in from the account page, read the
/// connection mode once more.
///
/// The host sends account.changed while it installs the signed-in account,
/// before it records the online mode. A mode read on that event can still see
/// the signed-out mode, and nothing reads it again, so presence and
/// organizations stay closed. The host answers the sign-in request only after
/// the online mode is recorded, so one read when the sign-in finishes sees it.
/// Read only: it never writes a mode, retries a request or keeps a timer.
void bindSignInModeRefresh(
  ValueListenable<AccountProjection> account,
  ConnectionModeController? mode,
) {
  if (mode == null) return;
  var signingIn = account.value.operation == AccountOperation.signingIn;
  // The sign-in reply can move the account to a new generation first, so the
  // signed-in projection may arrive one or more updates after it.
  var finished = false;
  account.addListener(() {
    final value = account.value;
    if (signingIn && value.operation != AccountOperation.signingIn) {
      finished = true;
    }
    signingIn = value.operation == AccountOperation.signingIn;
    if (signingIn) finished = false;
    if (!finished) return;
    if (value.isSignedIn) {
      finished = false;
      if (!mode.allowsOnlineTraffic) unawaited(mode.refresh());
    } else if (value.sessionState == AccountSessionState.signedOut &&
        value.operation == AccountOperation.none) {
      finished = false; // Cancelled or failed.
    }
  });
}
