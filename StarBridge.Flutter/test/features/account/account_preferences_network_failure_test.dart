import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/features/account/bridge_account_failure.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

void main() {
  testWidgets(
    'network save failure keeps draft and offers the existing Retry action',
    (tester) async {
      final port = InMemoryAccountAdapter.forReview(
        AccountReviewState.signedIn,
      );
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        accountPort: port,
      );
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-command')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('account-menu-account-and-identity')),
      );
      await tester.pumpAndSettle();
      final module = composition.account;
      final draft = module.preferencesDraft;
      draft.setLocale('en-US');
      port.nextFailure = mapAccountBridgeFailure(
        const BridgeClientException(
          'profile.write_unavailable',
          retryable: true,
        ),
      );
      await module.savePreferences(
        locale: draft.locale,
        timeZone: draft.timeZone,
      );
      await tester.pumpAndSettle();
      expect(find.text('暂时连不上 SCM 服务，资料还没有保存。请检查网络后重试。'), findsOneWidget);
      expect(find.byKey(const Key('account-message-action')), findsOneWidget);
      expect(draft.locale, 'en-US');
      expect(draft.hasChanges, isTrue);
      final reads = port.readCount;
      final retry = find.byKey(const Key('account-message-action'));
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(port.readCount, greaterThan(reads));
      expect(draft.locale, 'en-US');
      expect(draft.hasChanges, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
