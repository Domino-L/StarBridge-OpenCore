import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'game_identity_verification.dart';
import 'game_identity_verification_dialog.dart';

/// SCM accepted the sign-in, but the account's game identity is not usable yet
/// and the user can fix that here. A pending check has nothing to submit.
bool signInNeedsVerification(String? code) =>
    code == 'firstUse.verification_required' ||
    code == 'firstUse.reverification_required';

/// The three states of an account whose SCM game identity is not usable yet.
bool signInAwaitsVerification(String? code) =>
    signInNeedsVerification(code) || code == 'firstUse.verification_pending';

/// Refusals raised after the browser authorization, by the game identity check.
bool signInStoppedAtIdentity(String? code) => const {
  'firstUse.verification_required',
  'firstUse.reverification_required',
  'firstUse.verification_pending',
  'firstUse.identity_mismatch',
  'firstUse.identity_unavailable',
  'firstUse.evidence_required',
  'firstUse.game_not_running',
  'firstUse.game_process_unreadable',
  'firstUse.game_other_folder',
  'firstUse.game_not_ready',
  'firstUse.log_changing',
  'firstUse.log_too_large',
  'firstUse.log_unreadable_scan',
  'firstUse.multiple_game_accounts',
  'firstUse.log_no_identity',
}.contains(code);

/// Refusals raised after both the authorization and the identity check.
bool signInStoppedWhileLoading(String? code) =>
    code == 'firstUse.account_unreachable' ||
    code == 'firstUse.installation_failed';

typedef SignInVerification = ({
  GameIdentityVerificationPort port,
  String? handle,
});

/// Reads the sign-in the Host is holding; null when there is none to verify.
typedef PrepareSignInVerification = Future<SignInVerification?> Function();

/// Makes the held sign-in's verification available to every login entry.
class SignInVerificationScope extends InheritedWidget {
  const SignInVerificationScope({
    required this.prepare,
    required super.child,
    super.key,
  });

  final PrepareSignInVerification? prepare;

  static PrepareSignInVerification? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<SignInVerificationScope>()
      ?.prepare;

  @override
  bool updateShouldNotify(SignInVerificationScope oldWidget) =>
      (prepare == null) != (oldWidget.prepare == null);
}

/// Opens the shared verification panel for the held sign-in. False when the
/// Host has nothing to verify, so the caller can say so.
Future<bool> openSignInVerification(
  BuildContext context, {
  required InteractionSource source,
  required VoidCallback onVerified,
}) async {
  final prepare = context
      .getInheritedWidgetOfExactType<SignInVerificationScope>()
      ?.prepare;
  final SignInVerification? ready;
  try {
    ready = await prepare?.call();
  } on Object {
    return false;
  }
  if (!context.mounted) return true;
  if (ready == null || !ready.port.supportsGameIdentityVerification) {
    return false;
  }
  await showGameIdentityVerificationDialog(
    context,
    ready.port,
    initialHandle: ready.handle,
    // The Host verifies only the identity it confirmed in the game log.
    handleFixed: ready.handle?.isNotEmpty ?? false,
    source: source,
    onVerified: onVerified,
  );
  return true;
}
