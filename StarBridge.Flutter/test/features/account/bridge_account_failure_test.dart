import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/account/bridge_account_failure.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

void main() {
  for (final entry in {
    'firstUse.installation_failed': 'account.error.onlineSetupFailed',
    'firstUse.recovery_required': 'account.error.onlineSetupFailed',
    'firstUse.context_changed': 'account.error.loginContextChanged',
    'account.credential_temporarily_unavailable':
        'account.error.credentialTemporarilyUnavailable',
    'account.scm_unreachable': 'account.error.scmUnreachable',
    'account.login_network_interrupted': 'account.error.networkInterrupted',
    'account.login_route_switched_restart':
        'account.error.loginRouteSwitchedRestart',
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

  test('an unreachable SCM server is named, not the account', () {
    for (final (locale, text) in [
      (const Locale('zh', 'CN'), 'SCM 服务器暂时无法访问，请稍后再试。'),
      (const Locale('zh', 'TW'), 'SCM 伺服器暫時無法存取，請稍後再試。'),
      (
        const Locale('en'),
        "The SCM server can't be reached right now. Please try again later.",
      ),
    ]) {
      expect(
        AppStrings.resolve(locale).text('account.error.scmUnreachable'),
        text,
      );
    }
    final chinese = AppStrings.resolve(
      const Locale('zh', 'CN'),
    ).text('account.error.scmUnreachable');
    expect(chinese, isNot(contains('账号')));
    expect(chinese, isNot(contains('验证')));
  });
}
