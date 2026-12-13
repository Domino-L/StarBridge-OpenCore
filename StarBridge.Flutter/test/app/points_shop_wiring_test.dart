import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/routing/user_page_navigation.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_page.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_client.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/host/native_host_connector.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../features/daily_sign/daily_sign_fakes.dart';
import '../features/friends/social_layout_test.dart' show size;
import '../features/overlay_settings/overlay_appearance_preview_page_test.dart'
    show Workspace;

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
        'points.readCatalog' => {'items': <Object?>[]},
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
  testWidgets('the shell capsule follows the host points capability', (
    tester,
  ) async {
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
        host.bridge.seen.where((request) => request.name.startsWith('points.')),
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

      host.session.acceptHostCapabilities([]);
      await tester.pumpAndSettle();
      expect(capsule, findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      app.dispose();
      preferences.dispose();
      await tester.runAsync(host.close);
      await tester.pump();
    }
  });

  testWidgets(
    'cancelled appearance navigation leaves the next overlay visit ordinary',
    (tester) async {
      size(tester, const Size(1600, 900));
      final app = AppComposition.forShellReview(
        windowChrome: InMemoryWindowChrome(),
        overlayWorkspacePort: Workspace(configurations: []),
      );
      final destination = ValueNotifier<OpenDestinationIntent?>(null);
      final navigation = UserPageNavigation();
      addTearDown(app.dispose);
      addTearDown(destination.dispose);
      const panel = Key('guarded-user-page');
      final center = find.byKey(const Key('overlay-appearance-center'));
      await tester.pumpWidget(
        scopedApp(
          StarBridgeShell(
            composition: app,
            exampleSceneControl: const ExampleSceneControl.hidden(),
            navigationRequests: destination,
            userNavigation: navigation,
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();

      var allowLeave = false;
      var confirmations = 0;
      unawaited(
        navigation.open!(
          tester.element(find.byType(StarBridgeShell)),
          (context) => Builder(
            builder: (context) {
              UserPageLeaveScope.maybeOf(context)!.confirm = () async {
                confirmations++;
                return allowLeave;
              };
              return const SizedBox(key: panel);
            },
          ),
          'navigation.profile',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);

      destination.value = const OpenDestinationIntent(
        '/overlay?section=appearance',
      );
      await tester.pumpAndSettle();
      expect(confirmations, 1);
      expect(find.byKey(panel), findsOneWidget);

      allowLeave = true;
      destination.value = const OpenDestinationIntent('/overlay');
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      expect(find.byType(OverlayWorkspacePage), findsOneWidget);
      expect(center, findsNothing);

      destination.value = const OpenDestinationIntent(
        '/overlay?section=appearance',
      );
      await tester.pumpAndSettle();
      expect(center, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
