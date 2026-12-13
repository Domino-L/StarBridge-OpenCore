import 'account_port.dart';

/// Optional phased reads. Preparation is scheduled by the existing app idle
/// owner; neither this contract nor a display cache grants authorization.
abstract interface class AccountReadPreparationPort {
  bool get supportsStagedReads;
  bool get hasPendingReadPreparation;
  bool get shouldRetryReadPreparation;
  Future<AccountPortResult?> prepareNextRead({bool retry = false});
  void cancelReadPreparation();
}

/// Feedback 3 follow-up (12-03): an explicit retry or sign-in drops a status
/// read that stalled, so the Host cancels it instead of the new request
/// queuing behind it at the account dispatch gate.
abstract interface class AccountStalledReadPort {
  void abandonStalledRead();
}

void abandonStalledRead(AccountPort port) {
  if (port case final AccountStalledReadPort stalled) {
    stalled.abandonStalledRead();
  }
}

abstract interface class AccountReadPreparation {
  bool get supportsPreparedReads;
  Future<bool> prepareNextRead();
  void cancelReadPreparation();
}
