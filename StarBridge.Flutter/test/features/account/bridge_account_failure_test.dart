import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/account/bridge_account_failure.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

void main() {
  for (final entry in {
    'account.authorization_expired': 'account.error.authorizationExpired',
    'account.authorization_incomplete': 'account.error.authorizationIncomplete',
  }.entries) {
    test('${entry.key} maps to its authorization message', () {
      final failure = mapAccountBridgeFailure(
        BridgeClientException(entry.key, retryable: true),
      );
      expect(failure.code, entry.key);
      expect(failure.messageKey, entry.value);
      expect(failure.retryable, isTrue);
    });
  }
}
