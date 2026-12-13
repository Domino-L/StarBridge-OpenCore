import 'package:flutter/foundation.dart';

import 'account_models.dart';
import 'account_port.dart';
import 'account_read_preparation.dart';
import 'account_restore_display_projection.dart';

extension AccountQuietReadOwner on ValueNotifier<AccountProjection> {
  /// Once a remembered account's restore display was shown, no failed read is
  /// quiet until a read returns a session snapshot (withdrawal and retries
  /// keep it).
  bool isQuietRead(AccountPortResult result) => value.isQuietRead(
    result,
    restoring: restoreDisplaySeen(
      this,
      settledBySnapshot: result.snapshot != null,
    ),
  );
}

/// Signing in is not a mode: a failed background account read while signed
/// out must not raise the account-error banner. It is re-read once quietly.
extension AccountQuietSignedOutRead on AccountProjection {
  /// Call only for a background read; user-started actions keep failures.
  bool isQuietRead(AccountPortResult result, {bool restoring = false}) {
    final snapshot = result.snapshot;
    if (sessionState == AccountSessionState.loading &&
        !restoring &&
        profile == null &&
        !isPreparingDisplay &&
        retainedReadId == null) {
      // A disconnected Host is not an account error; keep it visible.
      return result.failure != null &&
          result.failure!.code != 'bridge.disconnected' &&
          snapshot == null;
    }
    return result.failure != null &&
        sessionState == AccountSessionState.signedOut &&
        // A failed read can still carry a newer session (e.g. signed in with
        // a profile read failure): that snapshot must be applied, not hidden.
        (snapshot == null ||
            snapshot.sessionState == AccountSessionState.signedOut);
  }

  AccountProjection withoutQuietReadFailure() =>
      sessionState == AccountSessionState.loading
      ? AccountProjection.fromSnapshot(
          AccountHostSnapshot.signedOut(generation: generation),
        )
      : copyWith(
          operation: AccountOperation.none,
          clearFailure: true,
          clearNotice: true,
        );

  /// What profile recovery does now. A quiet signed-out read always gets one
  /// retry; recovery never resets that budget.
  ProfileRecoveryStep profileRecoveryStep(
    AccountReadPreparationPort? preparation, {
    required bool quiet,
    required bool disposed,
    required int attempt,
    required int backoffLength,
  }) {
    if (!quiet && preparation?.hasPendingReadPreparation == true) {
      return ProfileRecoveryStep.wait;
    }
    if (disposed ||
        !quiet &&
            (!isSignedIn ||
                !(preparation != null
                    ? preparation.shouldRetryReadPreparation
                    : profileFreshness == AccountProfileFreshness.cached))) {
      return ProfileRecoveryStep.reset;
    }
    if (isBusy || attempt >= (quiet ? 1 : backoffLength)) {
      return ProfileRecoveryStep.wait;
    }
    return ProfileRecoveryStep.schedule;
  }
}

/// wait: leave the attempt count; reset: clear it; schedule: start a retry.
enum ProfileRecoveryStep { wait, reset, schedule }
