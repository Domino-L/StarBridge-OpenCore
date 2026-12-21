import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_client.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/host/native_host_connector.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../daily_sign/daily_sign_fakes.dart';
import '../friends/social_layout_test.dart' show size;

final class PointsRegistryHost implements NativeHostLease {
  final bridge = DailySignTestHost((request) {
    return {
      'schemaVersion': 1,
      ...switch (request.name) {
        'points.readSummary' => {
          'balance': 200,
          'earnedTotal': 200,
          'spentTotal': 0,
          'backfill': {'own': 'done', 'scm': 'done'},
        },
        'points.readCatalog' => {
          'items': [
            {
              'id': 'visor.verdict-v2',
              'kind': 'visor_appearance',
              'price': 100,
            },
          ],
        },
        'points.readOwned' => {'items': <Object?>[]},
        'points.readEntries' => {'entries': <Object?>[]},
        _ => <String, Object?>{},
      },
    };
  }, supported: false);

  @override
  BridgeClientSession get session => bridge.session;

  @override
  final terminated = Completer<NativeHostTermination>().future;

  @override
  Future<void> close() => bridge.close();
}

void main() {
  testWidgets(
    'the registry repaints the button when only points.redeem changes',
    (tester) async {
      size(tester, const Size(1600, 900));
      final host = PointsRegistryHost();
      final preferences = InMemoryAppPreferences();
      final app = AppComposition.forConnectedProduct(
        nativeHost: host,
        preferences: preferences,
        windowChrome: InMemoryWindowChrome(),
      );
      try {
        final scope = app.features.byRoute(pointsShopRoute).appScopeBuilder!;
        final capsule = find.byKey(const Key('top-points-capsule'));
        await tester.pumpWidget(
          scopedApp(
            scope(
              StarBridgeShell(
                composition: app,
                exampleSceneControl: const ExampleSceneControl.hidden(),
              ),
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pumpAndSettle();
        expect(capsule, findsNothing);
        expect(
          host.bridge.seen.where(
            (request) => request.name.startsWith('points.'),
          ),
          isEmpty,
        );

        host.session.acceptHostCapabilities([
          BridgePointsClient.readSummaryCapability,
          'points.readCatalog',
          'points.readOwned',
          'points.readEntries',
        ]);
        for (var frame = 0; frame < 10 && capsule.evaluate().isEmpty; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(capsule, findsOneWidget);
        await tester.tap(capsule);
        await tester.pumpAndSettle();
        expect(find.byType(PointsShopPage), findsOneWidget);
        expect(find.byKey(const Key('points-shop-shelves')), findsOneWidget);

        await tester.tap(find.byKey(const Key('points-card-visor.verdict-v2')));
        await tester.pumpAndSettle();
        final redeem = find.ancestor(
          of: find.byKey(const Key('points-redeem-confirm-action')),
          matching: find.byType(StarBridgeActionButton),
        );
        StarBridgeActionButton button() => tester.widget(redeem);
        final readCapabilities = host.session.hostCapabilities.toList();
        expect(button().onActivate, isNull);

        host.session.acceptHostCapabilities([
          ...readCapabilities,
          'points.redeem',
        ]);
        await tester.pumpAndSettle();
        expect(button().onActivate, isNotNull);

        host.session.acceptHostCapabilities(readCapabilities);
        await tester.pumpAndSettle();
        expect(button().onActivate, isNull);
        expect(capsule, findsOneWidget);
        expect(find.byType(PointsShopPage), findsOneWidget);
        expect(
          host.bridge.seen.where((request) => request.name == 'points.redeem'),
          isEmpty,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        app.dispose();
        preferences.dispose();
        await tester.runAsync(host.close);
        await tester.pump();
      }
    },
  );
}
