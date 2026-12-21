import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/account_shell_chrome.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/widgets/account_menu.dart';
import 'package:starbridge_flutter/app/shell/widgets/connection_status_notice.dart';
import 'package:starbridge_flutter/design_system/brand/scm_success_motion.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'login_firstuse_harness.dart';

void main() {
  setUpAll(loadFonts);
  setUpAll(ScmSuccessMotion.verifyArtwork);
  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'US')]) {
    final strings = AppStrings.resolve(locale);
    final fallback = strings.text('account.error.unavailable');
    for (final (code, key) in const [
      ('firstUse.evidence_required', null),
      ('firstUse.sign_in_not_confirmed', null),
      ('firstUse.new_reason', null),
      ('account.authorization_expired', 'account.error.authorizationExpired'),
      ('account.unknown', 'account.error.unavailable'),
    ]) {
      final expected = key == null
          ? OnboardingCopy(locale).failure(code)
          : strings.text(key);

      testWidgets('sign-in dialog: $locale $code', (tester) async {
        final port = await openFailedLogin(tester, locale, code);
        final dialog = find.byKey(loginDialog);
        Finder inDialog(String text) =>
            find.descendant(of: dialog, matching: find.text(text));
        expect(inDialog(expected), findsOneWidget);
        if (key == null) {
          expect(inDialog(fallback), findsNothing);
          expect(port.commands.whereType<BeginAccountLogin>(), hasLength(1));
          port.nextFailure = loginFailure(code);
          await tester.tap(find.byKey(const Key('account-login-retry')));
          await tester.pumpAndSettle();
          expect(port.commands.whereType<BeginAccountLogin>(), hasLength(2));
          expect(inDialog(expected), findsOneWidget);
        }
        await closeFailedLogin(tester);
      });

      testWidgets('connection status: $locale $code', (tester) async {
        final port = InMemoryAccountAdapter();
        final module = createAccountModule(port);
        addTearDown(module.dispose);
        await module.initialize();
        final chrome = AccountShellChrome(
          base: InMemoryShellChrome(
            initial: InMemoryShellChrome.connectedProjection,
          ),
          account: module,
        );
        addTearDown(chrome.dispose);
        port.nextFailure = loginFailure(code);
        await module.beginLogin();
        final projection = chrome.projection.value;
        final issue = projection.connectionIssue!;
        expect(projection.accountIssue, issue);
        expect(issue.detailKey, key ?? 'account.error.unavailable');
        await tester.pumpWidget(
          loginTestApp(locale, ConnectionStatusNotice(issue: issue)),
        );
        await tester.pumpAndSettle();
        expect(find.text(expected), findsOneWidget);
        if (key == null) expect(find.text(fallback), findsNothing);

        await tester.pumpWidget(
          loginTestApp(
            locale,
            Align(
              alignment: Alignment.topRight,
              child: AccountMenu(
                destinations: const [],
                projection: projection,
                expanded: true,
                onSelect: (_) {},
                onLogin: () {},
                onLogout: () {},
                onIssueAction: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tooltip = tester.widget<StarBridgeTooltip>(
          find.ancestor(
            of: find.byKey(const Key('account-command')),
            matching: find.byType(StarBridgeTooltip),
          ),
        );
        expect(tooltip.message, contains(expected));
        await tester.tap(find.byKey(const Key('account-command')));
        await tester.pumpAndSettle();
        expect(find.text(expected), findsOneWidget);
        if (key == null) expect(find.text(fallback), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  test(
    'same fallback key preserves distinct reasons and locale changes',
    () async {
      final port = InMemoryAccountAdapter();
      final module = createAccountModule(port);
      addTearDown(module.dispose);
      await module.initialize();
      final chrome = AccountShellChrome(
        base: InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection,
        ),
        account: module,
      );
      addTearDown(chrome.dispose);
      const code = 'firstUse.evidence_required';
      port.nextFailure = loginFailure(code);
      await module.beginLogin();
      final first = chrome.projection.value.connectionIssue!;
      for (final locale in AppStrings.supportedLocales) {
        expect(
          first.detail(AppStrings.resolve(locale)),
          OnboardingCopy(locale).failure(code),
        );
      }
      port.nextFailure = loginFailure(code);
      await module.beginLogin();
      final same = chrome.projection.value.connectionIssue!;
      expect(same, first);
      expect(same.hashCode, first.hashCode);
      port.nextFailure = loginFailure('firstUse.sign_in_not_confirmed');
      await module.beginLogin();
      final other = chrome.projection.value.connectionIssue!;
      expect(other.detailKey, first.detailKey);
      expect(other, isNot(first));
    },
  );
}
