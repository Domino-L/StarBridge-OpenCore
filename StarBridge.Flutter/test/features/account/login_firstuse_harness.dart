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
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

const captureBoundary = Key('login-firstuse-capture');
const loginDialog = Key('account-login-dialog');

AccountFailure loginFailure(String code) =>
    mapAccountBridgeFailure(BridgeClientException(code, retryable: true));

Widget loginTestApp(Locale locale, Widget body) => RepaintBoundary(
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
    home: Scaffold(body: body),
  ),
);

Future<InMemoryAccountAdapter> openFailedLogin(
  WidgetTester tester,
  Locale locale,
  String code,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(960, 680);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final port = InMemoryAccountAdapter();
  final module = createAccountModule(port);
  addTearDown(module.dispose);
  await module.initialize();
  await tester.pumpWidget(loginTestApp(locale, AccountPage(module: module)));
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
