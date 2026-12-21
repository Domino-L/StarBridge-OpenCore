import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';

/// zh UI never shows component names (Native Host, Flutter) or design-doc
/// wording; these lines reach users while the local service reconnects.
void main() {
  test('reconnect and old privacy copy is plain Chinese', () {
    const keys = [
      'connection.host.disconnected.detail',
      'overlay.hostUnavailable',
      'account.compatibility.dialog.security',
      'profile.error.hostUnavailable',
      'help.legal.licenses.body',
      'settings.privacy.description',
      'settings.privacy.error.hostUnavailable',
      'settings.privacy.friends.description',
      'settings.privacy.events.description',
      'settings.privacy.authorityNotice',
    ];
    final jargon = RegExp(
      r'Native|Host|Flutter|WPF|权威|權威|投影|语义|語意|模拟|模擬|尚未接入',
    );
    for (final locale in AppStrings.supportedLocales) {
      if (locale.languageCode != 'zh') continue;
      final strings = AppStrings.resolve(locale);
      for (final key in keys) {
        expect(strings.text(key), isNot(key));
        expect(jargon.hasMatch(strings.text(key)), isFalse, reason: '$locale $key');
      }
    }
  });
}
