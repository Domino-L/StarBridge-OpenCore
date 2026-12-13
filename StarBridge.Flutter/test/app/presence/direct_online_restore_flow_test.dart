import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';

class RetainedAccount implements AccountModule {
  RetainedAccount(this.generation, {bool coldStart = false}) {
    if (coldStart) {
      projection.value = const AccountProjection.loading().copyWith(
        operation: AccountOperation.none,
        sessionState: AccountSessionState.credentialTemporarilyUnavailable,
        failure: const AccountFailure(
          code: 'account.local_mode',
          messageKey: 'account.error.unavailable',
          retryable: false,
        ),
      );
    }
  }
  final int Function() generation;
  int refreshes = 0;
  @override
  final ValueNotifier<AccountProjection> projection = ValueNotifier(
    const AccountProjection.loading().copyWith(
      sessionState: AccountSessionState.signedIn,
      identity: const AccountIdentityProjection(
        state: AccountIdentityState.match,
        sensitiveWritesAllowed: true,
        authoritativeHandle: 'Pilot-Example',
      ),
    ),
  );
  @override
  Future<AccountActionResult> refresh() async {
    refreshes++;
    projection.value = const AccountProjection.loading().copyWith(
      generation: generation(),
      operation: AccountOperation.none,
      sessionState: AccountSessionState.signedIn,
      identity: const AccountIdentityProjection(
        state: AccountIdentityState.match,
        sensitiveWritesAllowed: true,
        authoritativeHandle: 'Pilot-Example',
      ),
    );
    return const AccountActionResult(AccountActionOutcome.completed);
  }

  @override
  void dispose() => projection.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected account operation');
}

// Manual offline and resume online were removed (D536); helpers stay for
// other tests that share the retained-account fixture.
void main() {}
