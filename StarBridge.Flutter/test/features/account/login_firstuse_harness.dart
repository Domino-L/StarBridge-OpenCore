import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_page.dart';
import 'package:starbridge_flutter/features/account/bridge_account_failure.dart';
import 'package:starbridge_flutter/features/account/game_identity_verification.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/account/sign_in_verification.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

const captureBoundary = Key('login-firstuse-capture');
const loginDialog = Key('account-login-dialog');

AccountFailure loginFailure(String code) =>
    mapAccountBridgeFailure(BridgeClientException(code, retryable: true));

/// SCM answers the first request with [outcome]; `alreadyVerified` ends the flow.
final class FakeSignInVerification implements GameIdentityVerificationPort {
  GameIdentityOutcome outcome = GameIdentityOutcome.alreadyVerified;
  bool held = true;
  int prepared = 0;
  final handles = <String>[];

  Future<SignInVerification?> prepare() async {
    prepared++;
    return held ? (port: this, handle: 'Pilot-Example') : null;
  }

  @override
  bool get supportsGameIdentityVerification => true;
  @override
  Stream<void> get supportChanges => const Stream.empty();
  @override
  void beginFlow() {}
  @override
  Future<GameIdentityResult> requestVerificationCode(String handle) async {
    handles.add(handle);
    return GameIdentityResult(outcome);
  }

  @override
  Future<GameIdentityResult> submitVerification(
    String handle,
    String contact,
  ) async => const GameIdentityResult(GameIdentityOutcome.unavailable);
  @override
  Future<bool> openRsiProfile() async => false;
}

Widget loginTestApp(
  Locale locale,
  Widget body, {
  FakeSignInVerification? verification,
}) => RepaintBoundary(
  key: captureBoundary,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(
      FutureRestraintStyle.resolve(AppearanceMode.dark),
      locale,
    ),
    builder: (_, child) =>
        SignInVerificationScope(prepare: verification?.prepare, child: child!),
    home: Scaffold(body: body),
  ),
);

Future<InMemoryAccountAdapter> openFailedLogin(
  WidgetTester tester,
  Locale locale,
  String code, {
  FakeSignInVerification? verification,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(960, 680);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final port = InMemoryAccountAdapter();
  final module = createAccountModule(port);
  addTearDown(module.dispose);
  await module.initialize();
  await tester.pumpWidget(
    loginTestApp(
      locale,
      AccountPage(module: module),
      verification: verification,
    ),
  );
  await tester.pumpAndSettle();
  port.nextFailure = loginFailure(code);
  await tester.tap(find.byKey(const Key('account-login')));
  await tester.pumpAndSettle();
  expect(find.byKey(loginDialog), findsOneWidget);
  return port;
}

Future<void> closeFailedLogin(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('account-cancel-login')));
  await tester.pumpAndSettle();
  expect(find.byKey(loginDialog), findsNothing);
}
