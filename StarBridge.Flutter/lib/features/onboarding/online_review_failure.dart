import '../../platform/bridge/bridge_client_session.dart';

abstract interface class OnlineReviewFailure {
  String get code;

  static String codeOf(Object failure) => switch (failure) {
    OnlineReviewFailure(:final code) => code,
    BridgeRemoteException(:final code) =>
      hostCodes.contains(code) ? 'host:$code' : 'host:other',
    BridgeStaleGenerationException() => 'client:generation',
    BridgeTimeoutException() => 'transport:timeout',
    BridgeCancelledException() => 'transport:cancelled',
    _ => 'transport:other',
  };

  // Host codes are protocol constants. Never forward unrecognized wire text.
  static const hostCodes = {
    'firstUse.completion_read_failed',
    'firstUse.completion_write_failed',
    'firstUse.context_changed',
    'firstUse.evidence_required',
    'firstUse.invalid_request',
    'firstUse.invalid_state',
    'firstUse.mode_failed',
    'firstUse.mode_read_failed',
    'firstUse.mode_receipt_read_failed',
    'firstUse.mode_receipt_required',
    'firstUse.mode_receipt_write_failed',
    'firstUse.mode_write_failed',
    'firstUse.online_review_failed',
    'firstUse.operation_in_progress',
    'firstUse.reauthorization_required',
    'firstUse.recovery_required',
    'firstUse.resume_required',
    'firstUse.revision_conflict',
    'firstUse.sign_in_not_confirmed',
  };
}

final class OnlineReviewRequestFailure extends StateError
    implements OnlineReviewFailure {
  OnlineReviewRequestFailure(this.code) : super(code);

  @override
  final String code;
}
