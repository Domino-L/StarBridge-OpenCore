import 'account_payload_decoder.dart';
import 'password_recovery.dart';

/// Reads a password-recovery reply; anything unexpected reads as unavailable.
PasswordRecoveryResult decodePasswordRecoveryReply(
  String action,
  Map<String, Object?> payload,
) {
  AccountPayloadDecoder.requireSchema(payload);
  const outcomes = {
    'codeRequested',
    'reset',
    'invalidEmail',
    'invalidCode',
    'invalidPassword',
    'commonPassword',
    'throttled',
    'unavailable',
    'busy',
  };
  final outcome = payload['outcome'];
  if (outcome is! String ||
      !outcomes.contains(outcome) ||
      (outcome == 'reset' && action != 'account.confirmPasswordReset') ||
      (outcome == 'codeRequested' &&
          action != 'account.sendPasswordResetCode')) {
    return const PasswordRecoveryResult('unavailable');
  }
  final retry = payload['retryAfterSeconds'];
  return PasswordRecoveryResult(
    outcome,
    retryAfterSeconds: retry is int ? retry.clamp(0, 3600) : 0,
  );
}
