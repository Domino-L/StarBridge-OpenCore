import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'account_models.dart';
import 'account_module.dart';
import 'account_operation_motion.dart';

/// The Host's First Use installation lane never reopens sign-in, so it
/// refuses account.login with this code (TODO 88). Until StarBridge restarts
/// on the ordinary runtime, "Update SCM authorization" can only say so.
const firstUseSignInRefused = 'firstUse.candidate_not_attached';

/// Remembered per account owner: a later read clears the failure, but the
/// lane lasts until the app restarts and a new owner is created.
final _restartRequired = Expando<bool>('authorizationUpgradeRestartRequired');

/// The refusal an authorization-upgrade click got. Sign-out, cancel and the
/// ordinary sign-in dialog get the same code on this lane; they keep their
/// own messages. The in-flight mark lets listeners recognise the refusal as
/// soon as the projection carries it, before the command returns.
final _upgradeInFlight = Expando<bool>('authorizationUpgradeInFlight');
final _upgradeRefusal = Expando<AccountFailure>('authorizationUpgradeRefusal');

bool authorizationUpgradeNeedsRestart(AccountModule owner) =>
    _restartRequired[owner] == true ||
    isAuthorizationUpgradeRefusal(owner, owner.projection.value.failure);

bool isAuthorizationUpgradeRefusal(
  AccountModule owner,
  AccountFailure? failure,
) =>
    failure != null &&
    failure.code == firstUseSignInRefused &&
    (_upgradeInFlight[owner] == true ||
        identical(failure, _upgradeRefusal[owner]));

/// Every "Update SCM authorization" entry signs in through here. Each click
/// still asks the Host, so the refusal (and its notice) answers every click.
Future<AccountActionResult> runAuthorizationUpgrade(
  AccountModule owner,
  InteractionSource source,
) async {
  _upgradeInFlight[owner] = true;
  final AccountActionResult result;
  try {
    result = await runAccountMotionCommand(
      owner,
      AccountOperation.signingIn,
      source,
      owner.beginLogin,
    );
  } finally {
    _upgradeInFlight[owner] = null;
  }
  if (result.failure case final failure?
      when failure.code == firstUseSignInRefused) {
    _restartRequired[owner] = true;
    _upgradeRefusal[owner] = failure;
  }
  return result;
}
