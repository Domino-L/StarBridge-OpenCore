import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/settings/entitlement_redemption_dialog.dart';

import '../communities/bridge_communities_test.dart' show CommunityHarness;

void main() {
  Widget app(Widget child) => MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppStrings.supportedLocales,
    home: Scaffold(body: child),
  );
  for (final beforeDispatch in [true, false]) {
    testWidgets('Redemption timeout before dispatch=$beforeDispatch', (
      tester,
    ) async {
      const command = 'account.redeemLegacyEntitlements';
      final held = {beforeDispatch ? 'account.getCurrent' : command};
      final host = CommunityHarness(
        legacy: true,
        capabilities: [command],
        holdNames: held,
        responses: {
          command: {'schemaVersion': 1, 'outcome': 'redeemed'},
        },
      );
      addTearDown(host.close);
      final owner = ValueNotifier(
        const AccountProjection.loading().copyWith(
          sessionState: AccountSessionState.legacySignedIn,
          generation: host.session.activeGeneration,
        ),
      );
      addTearDown(owner.dispose);
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showLegacyEntitlementRedemptionDialog(
                context,
                owner,
                host.session,
              ),
              child: const Text('Open redemption'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open redemption'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      final submit = find.byType(FilledButton);
      await tester.enterText(field, 'test-code');
      await tester.pump();
      await tester.tap(submit);
      await tester.pump();
      expect(host.requestNames, [
        'account.getCurrent',
        if (!beforeDispatch) command,
      ]);
      await tester.pump(const Duration(seconds: 51));
      await tester.pumpAndSettle();
      expect(host.requestNames, [
        'account.getCurrent',
        if (!beforeDispatch) command,
      ]);
      expect(tester.widget<TextField>(field).enabled, beforeDispatch);
      expect(
        tester.widget<FilledButton>(submit).onPressed,
        beforeDispatch ? isNotNull : isNull,
      );
      if (beforeDispatch) {
        expect(
          find.text('Redemption is temporarily unavailable. Try again later.'),
          findsOneWidget,
        );
        held.clear();
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(host.requestNames, [
          'account.getCurrent',
          'account.getCurrent',
          command,
        ]);
        expect(find.text('Redeemed. Entitlements updated.'), findsOneWidget);
      } else {
        expect(
          find.textContaining('The result is unconfirmed.'),
          findsOneWidget,
        );
      }
    });
  }

  testWidgets('SCM unsupported never exposes submission', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      app(
        EntitlementRedemptionDialog(
          supported: false,
          redeem: (_) async {
            calls++;
            return 'redeemed';
          },
        ),
      ),
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(calls, 0);
  });
  testWidgets('single submit disables duplicates and clears successful code', (
    tester,
  ) async {
    var calls = 0;
    final pending = Completer<String>();
    await tester.pumpWidget(
      app(
        EntitlementRedemptionDialog(
          supported: true,
          redeem: (_) {
            calls++;
            return pending.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test-code');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    expect(calls, 1);
    pending.complete('redeemed');
    await tester.pumpAndSettle();
    expect(find.text('Redeemed. Entitlements updated.'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });
  testWidgets('uncertainty does not replay and disables repeat', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      app(
        EntitlementRedemptionDialog(
          supported: true,
          redeem: (_) async {
            calls++;
            throw Exception('synthetic');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test-code');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });
}
