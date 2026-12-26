import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/widgets/connection_status_notice.dart';
import 'package:starbridge_flutter/design_system/brand/scm_success_motion.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/account_view_components.dart';
import 'package:starbridge_flutter/features/account/game_identity_verification.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'login_firstuse_harness.dart';

// D1726, user screenshot 2026-12-21: a sign-in refused for the game identity
// offered only retry, copy and close.
const _required = 'firstUse.verification_required';
const _again = 'firstUse.reverification_required';
const _verify = Key('account-login-verify');
const _retry = Key('account-login-retry');
const _primary = Key('game-identity-primary');

Finder _inDialog(Finder finder) =>
    find.descendant(of: find.byKey(loginDialog), matching: finder);

void main() {
  setUpAll(loadFonts);
  setUpAll(ScmSuccessMotion.verifyArtwork);

  for (final locale in AppStrings.supportedLocales) {
    final strings = AppStrings.resolve(locale);
    for (final code in [_required, _again]) {
      testWidgets('$locale $code verifies and continues the sign-in', (
        tester,
      ) async {
        final verification = FakeSignInVerification();
        final port = await openFailedLogin(
          tester,
          locale,
          code,
          verification: verification,
        );
        expect(
          _inDialog(find.text(OnboardingCopy(locale).failure(code))),
          findsOneWidget,
        );
        expect(
          _inDialog(
            find.textContaining(strings.text('account.login.stage.identity')),
          ),
          findsOneWidget,
        );
        expect(
          _inDialog(
            find.textContaining(strings.text('account.login.stage.authorize')),
          ),
          locale.languageCode == 'en' ? findsOneWidget : findsNothing,
          reason: 'English "Authorize" is a prefix of "Authorized".',
        );
        await tester.tap(find.byKey(_verify));
        await tester.pumpAndSettle();
        expect(port.commands.whereType<BeginAccountLogin>(), hasLength(1));
        // The Handle from the game log is shown, not asked for.
        expect(find.byKey(const Key('game-identity-handle')), findsNothing);
        expect(
          find.byKey(const Key('game-identity-handle-fixed')),
          findsOneWidget,
        );
        expect(
          find.text(strings.text('account.gameIdentity.handleFromLog')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(_primary));
        await tester.pumpAndSettle();
        expect(verification.handles, ['Pilot-Example']);
        expect(port.commands.whereType<BeginAccountLogin>(), hasLength(2));
        expect(find.byKey(_verify), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    test('$locale names an unbound and a changed identity differently', () {
      final copy = OnboardingCopy(locale);
      final texts = {
        for (final code in [_required, _again, 'firstUse.verification_pending'])
          copy.failure(code),
      };
      expect(texts, hasLength(3));
      for (final code in [_required, _again, 'firstUse.verification_pending']) {
        expect(copy.failure(code, alwaysShowCode: true), copy.failure(code));
        expect(copy.failure(code), isNot(contains('firstUse')));
      }
    });
  }

  const zh = Locale('zh', 'CN');

  testWidgets('leaving the verification does not sign in again', (
    tester,
  ) async {
    final verification = FakeSignInVerification()
      ..outcome = GameIdentityOutcome.unavailable;
    final port = await openFailedLogin(
      tester,
      zh,
      _required,
      verification: verification,
    );
    await tester.tap(find.byKey(_verify));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_primary));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('game-identity-cancel')));
    await tester.pumpAndSettle();
    expect(port.commands.whereType<BeginAccountLogin>(), hasLength(1));
    expect(find.byKey(_verify), findsOneWidget);
    await closeFailedLogin(tester);
  });

  testWidgets('a changed game log identity is named, not sent on', (
    tester,
  ) async {
    final verification = FakeSignInVerification()
      ..outcome = GameIdentityOutcome.identityChanged;
    final port = await openFailedLogin(
      tester,
      zh,
      _required,
      verification: verification,
    );
    await tester.tap(find.byKey(_verify));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_primary));
    await tester.pumpAndSettle();
    expect(
      find.text(
        AppStrings.resolve(zh).text('account.gameIdentity.identityChanged'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('game-identity-cancel')));
    await tester.pumpAndSettle();
    expect(port.commands.whereType<BeginAccountLogin>(), hasLength(1));
    await closeFailedLogin(tester);
  });

  testWidgets('a sign-in the Host no longer holds is explained', (
    tester,
  ) async {
    final verification = FakeSignInVerification()..held = false;
    await openFailedLogin(tester, zh, _required, verification: verification);
    await tester.tap(find.byKey(_verify));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('account-login-verify-unavailable')),
      findsOneWidget,
    );
    expect(find.byKey(_retry), findsOneWidget);
    await closeFailedLogin(tester);
  });

  for (final (code, stage) in const [
    ('firstUse.verification_pending', 'account.login.stage.identity'),
    ('firstUse.identity_mismatch', 'account.login.stage.identity'),
    ('firstUse.account_unreachable', 'account.login.stage.loading'),
    ('firstUse.sign_in_not_confirmed', 'account.login.stage.authorize'),
  ]) {
    testWidgets('$code stops at its own step without a verify action', (
      tester,
    ) async {
      await openFailedLogin(
        tester,
        zh,
        code,
        verification: FakeSignInVerification(),
      );
      final strings = AppStrings.resolve(zh);
      expect(find.byKey(_verify), findsNothing);
      expect(
        _inDialog(find.textContaining(strings.text(stage))),
        findsOneWidget,
      );
      expect(
        _inDialog(
          find.textContaining(strings.text('account.login.stage.authorize')),
        ),
        stage == 'account.login.stage.authorize'
            ? findsOneWidget
            : findsNothing,
      );
      await closeFailedLogin(tester);
    });
  }

  testWidgets('the page repeats the reason only once the dialog is closed', (
    tester,
  ) async {
    final verification = FakeSignInVerification();
    final port = await openFailedLogin(
      tester,
      zh,
      _required,
      verification: verification,
    );
    final reason = find.text(OnboardingCopy(zh).failure(_required));
    expect(reason, findsOneWidget);
    await closeFailedLogin(tester);
    expect(
      find.descendant(of: find.byType(AccountMessagePanel), matching: reason),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('account-message-action')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_primary));
    await tester.pumpAndSettle();
    expect(verification.handles, hasLength(1));
    expect(port.commands.whereType<BeginAccountLogin>(), hasLength(2));
  });

  for (final (code, bannerAfter) in const [
    (_required, false),
    (_again, false),
    ('firstUse.verification_pending', false),
    ('firstUse.installation_failed', true),
  ]) {
    testWidgets('the shell shows $code once while the dialog is open', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final port = InMemoryAccountAdapter();
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        accountPort: port,
        // As AppComposition.forConnectedProduct; the default is a disconnected
        // Host, whose own banner comes first.
        shellChrome: InMemoryShellChrome(
          initial: InMemoryShellChrome.hostConnectedProjection,
        ),
      );
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-command')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('account-menu-account-and-identity')),
      );
      await tester.pumpAndSettle();
      port.nextFailure = loginFailure(code);
      await tester.tap(find.byKey(const Key('account-login')));
      await tester.pumpAndSettle();
      final reason = find.text(OnboardingCopy(zh).failure(code));
      expect(reason, findsOneWidget);
      expect(_inDialog(reason), findsOneWidget);
      expect(find.byType(ConnectionStatusNotice), findsNothing);
      await closeFailedLogin(tester);
      expect(composition.account.projection.value.failure?.code, code);
      expect(
        find.byType(ConnectionStatusNotice),
        bannerAfter ? findsOneWidget : findsNothing,
      );
    });
  }
}
