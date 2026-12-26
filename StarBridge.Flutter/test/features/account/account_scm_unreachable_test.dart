import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_login_dialog.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_page.dart';
import 'package:starbridge_flutter/features/account/bridge_account_adapter.dart';
import 'package:starbridge_flutter/features/account/bridge_account_legacy_presentation.dart';
import 'package:starbridge_flutter/features/communities/menu_directory_failure_policy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_read_state.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy_recovery.dart';
import 'package:starbridge_flutter/features/onboarding/online_review_failure.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

const _code = 'account.scm_unreachable';

class _Host {
  _Host() {
    _incoming = _pair.host.incoming.listen(_reply);
  }

  final _pair = InMemoryBridgeConnection.createPair();
  late final StreamSubscription<BridgeEnvelope> _incoming;
  late final session = BridgeClientSession(
    connection: _pair.client,
    sessionGeneration: 3,
  );
  int logins = 0;

  void _reply(BridgeEnvelope request) {
    final failed =
        request.name == 'account.login' ||
        request.name == 'account.getCompatibilityState';
    if (request.name == 'account.login') logins++;
    unawaited(
      _pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          accountContext: request.accountContext,
          status: failed ? 'error' : 'ok',
          error: failed
              ? const BridgeErrorBody(
                  code: _code,
                  message: 'Account operation failed.',
                  retryable: true,
                )
              : null,
          payload: failed
              ? const {}
              : const {'schemaVersion': 1, 'state': 'signedOut'},
        ),
      ),
    );
  }

  Future<void> close() async {
    await session.close();
    await _incoming.cancel();
    await _pair.host.close();
  }
}

Widget _app(Widget home) {
  const locale = Locale('zh', 'CN');
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
      .tokens;
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.runtimeSupportedLocales(),
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildStarBridgeTheme(tokens, locale),
    home: Scaffold(body: home),
  );
}

/// The generic errors that must not stand next to the block message.
void _expectOnlyBlock() {
  expect(find.textContaining('SCM 服务器暂时无法访问'), findsOneWidget);
  final strings = AppStrings.resolve(const Locale('zh', 'CN'));
  for (final key in const [
    'account.error.unavailable',
    'account.error.hostUnavailable',
    'account.error.networkInterrupted',
    'account.error.credentialTemporarilyUnavailable',
    'account.error.compatibilityUnavailable',
    'account.error.timeout',
    'account.credentialUnavailable.title',
    'account.reauthorization.title',
  ]) {
    expect(find.textContaining(strings.text(key)), findsNothing, reason: key);
  }
  expect(find.textContaining('请检查浏览器中的登录结果'), findsNothing);
  expect(find.textContaining('账号服务暂时不可用'), findsNothing);
}

void main() {
  testWidgets(
    'a sign-in stopped by the SCM block resets and can be tried again',
    (tester) async {
      final host = _Host();
      final module = createAccountModule(BridgeAccountAdapter(host.session));
      try {
        unawaited(module.initialize());
        await tester.pump();
        expect(module.projection.value.canLogin, isTrue);
        await tester.pumpWidget(_app(const SizedBox(key: Key('home'))));
        await tester.pump();
        unawaited(
          showAccountLoginDialog(
            tester.element(find.byKey(const Key('home'))),
            module,
          ),
        );
        for (var attempt = 1; attempt <= 2; attempt++) {
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(host.logins, attempt);
          final state = module.projection.value;
          expect(state.operation, isNot(AccountOperation.signingIn));
          expect(state.canLogin, isTrue);
          expect(state.failure?.code, _code);
          expect(find.text('SCM 服务器暂时无法访问，请稍后再试。'), findsOneWidget);
          _expectOnlyBlock();
          final retry = find.byKey(const Key('account-login-retry'));
          expect(retry, findsOneWidget);
          if (attempt == 1) await tester.tap(retry);
        }
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        module.dispose();
        await tester.pump();
        await tester.runAsync(host.close);
        await tester.pump();
      }
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  testWidgets('the account page names the block once', (tester) async {
    final host = _Host();
    final module = createAccountModule(BridgeAccountAdapter(host.session));
    try {
      unawaited(module.initialize());
      await tester.pump();
      await tester.pumpWidget(_app(AccountPage(module: module)));
      await tester.pump();
      expect(find.textContaining('SCM 服务器暂时无法访问'), findsNothing);
      unawaited(module.beginLogin());
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(module.projection.value.failure?.code, _code);
      _expectOnlyBlock();
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      module.dispose();
      await tester.pump();
      await tester.runAsync(host.close);
      await tester.pump();
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('first use and online review show the same text', () {
    final code = OnlineReviewFailure.codeOf(
      const BridgeRemoteException(_code, retryable: true),
    );
    for (final locale in AppStrings.supportedLocales) {
      final copy = OnboardingCopy(locale);
      final expected = AppStrings.resolve(
        locale,
      ).text('account.error.scmUnreachable');
      expect(copy.failure(_code), expected);
      expect(onlineReviewFailureText(copy, code), expected);
    }
  });

  test('the block is a temporary read failure everywhere', () async {
    const error = BridgeRemoteException(_code, retryable: true);
    expect(MenuDirectoryFailurePolicy.classifies(_code), isTrue);
    expect(MenuDirectoryFailurePolicy.retries(error), isTrue);
    expect(
      TradeChatReadState.isRecovering(
        const MarketplaceTradeError(_code),
        TradeChatAccountPhase.ready,
      ),
      isTrue,
    );

    final host = _Host();
    host.session.acceptHostCapabilities(const ['account.compatibility.read']);
    try {
      final result = await readLegacyAccountCompatibility(
        host.session,
        const BridgeAccountContext(
          environment: 'production',
          authority: 'fixture',
          subject: 'subject',
        ),
        const Duration(seconds: 5),
      );
      expect(
        result.identityState,
        AccountCompatibilityIdentityState.unavailable,
      );
    } finally {
      await host.close();
    }
  });
}
