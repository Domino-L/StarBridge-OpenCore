import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/composition/shell_top_bar_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_balance_source.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_client.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_intro_store.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../features/daily_sign/daily_sign_fakes.dart';
import '../features/friends/social_layout_test.dart' show size;

void main() {
  for (final startsSignedIn in [false, true]) {
    testWidgets(
      startsSignedIn
          ? 'real top bar retains sign-in capsule after host signs out'
          : 'real top bar mounts signed-out capsule with disabled scope',
      (t) async {
        size(t, const Size(1600, 900));
        final semantics = t.ensureSemantics();
        var signedIn = startsSignedIn;
        final host = DailySignTestHost(
          (_) => {'schemaVersion': 1, 'balance': 800},
          handleAccount: (_) => {
            'schemaVersion': 1,
            'state': signedIn ? 'signedIn' : 'signedOut',
          },
        );
        void capabilities() => host.session.acceptHostCapabilities([
          'account.read',
          if (signedIn) 'points.readSummary',
        ]);
        capabilities();
        final balance = BridgePointsBalanceSource(
          BridgePointsClient(host.session),
        );
        final app = AppComposition.forShellReview(
          windowChrome: InMemoryWindowChrome(),
        );
        final focus = PointsShopFocus();
        final opened = <String>[];
        Future<void> mount() => t.pumpWidget(
          scopedApp(
            PointsScope(
              enabled: signedIn,
              balance: balance,
              focus: focus,
              intro: InMemoryPointsIntroStore(isSeen: true),
              child: Scaffold(
                body: Builder(
                  builder: (context) => composeShellTopBar(
                    composition: app,
                    selected: app.features.byRoute('/settings/account'),
                    projection: app.shellChrome.projection.value,
                    mode: ShellLayoutMode.wide,
                    context: context,
                    onSelect: (feature) => opened.add(feature.route),
                    onPrivacy: () {},
                  ),
                ),
              ),
            ),
            InteractionSuite.standard,
          ),
        );
        try {
          await mount();
          await t.pumpAndSettle();
          final capsule = find.byKey(const Key('top-points-capsule'));
          if (startsSignedIn) {
            expect(balance.state.value, const PointsBalanceKnown(800));
            expect(capsule, findsOneWidget);
            signedIn = false;
            host.session.advanceGeneration(2);
            capabilities();
            await mount();
            await t.pumpAndSettle();
          }
          expect(balance.state.value, isA<PointsBalanceSignedOut>());
          expect(capsule, findsOneWidget);
          expect(
            t.getSemantics(capsule).label,
            AppStrings.of(t.element(capsule))
                .text('points.capsule.signedOutLabel'),
          );
          expect(pointsShopAvailable(t.element(capsule)), isFalse);
          await t.tap(capsule);
          await t.pumpAndSettle();
          expect(opened, ['/settings/account']);
          expect(host.seen.where((r) => r.name == 'points.redeem'), isEmpty);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          semantics.dispose();
          balance.dispose();
          focus.dispose();
          app.dispose();
          // Stream shutdown must run outside the widget test's fake clock.
          await t.runAsync(host.close);
          await t.pump(Duration.zero);
        }
      },
    );
  }
}
