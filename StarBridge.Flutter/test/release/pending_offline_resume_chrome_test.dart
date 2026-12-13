import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';


final class PausedAccountPort implements AccountPort {
  @override
  Stream<AccountInvalidation> get invalidations => const Stream.empty();
  @override
  Future<AccountPortResult> read() async => const AccountPortResult.failed(
    AccountFailure(
      code: 'account.local_mode',
      messageKey: 'account.error.unavailable',
      retryable: false,
    ),
  );
  @override
  Future<AccountPortResult> execute(AccountPortCommand command) =>
      throw StateError('No account action belongs in this read-only repro.');
  @override
  Future<void> close() async {}
}

// The resume-online notice was removed (D536); helpers stay for shared tests.
void main() {}
