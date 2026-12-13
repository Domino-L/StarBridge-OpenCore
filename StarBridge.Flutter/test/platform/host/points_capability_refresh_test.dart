import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/points_shop_composition.dart';
import 'package:starbridge_flutter/features/overlay_settings/in_memory_overlay_settings_adapter.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_settings_module.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance_capsule.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/host/host_capability_refresh.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/daily_sign/daily_sign_fakes.dart';

const _baseCapabilities = ['host.lifecycle', 'account.read'];
const _pointsCapabilities = [
  'points.readSummary',
  'points.readCatalog',
  'points.readOwned',
  'points.readEntries',
  'points.redeem',
  'points.syncScm',
];
const _ready = {
  'ready': true,
  'hostInstanceId': 'synthetic-host',
  'hostCapabilities': [..._baseCapabilities, ..._pointsCapabilities],
};

void main() {
  for (final timesOut in [false, true]) {
    final failure = timesOut ? 'timeout' : 'error';
    testWidgets(
      'mode change retires Points entry and capsule through Ready $failure',
      (tester) async {
        final lateReady = Completer<Map<String, Object?>>();
        var readyRequests = 0;
        final host = DailySignTestHost(
          (request) => switch (request.name) {
            'host.ready' =>
              ++readyRequests == 1 && timesOut ? lateReady.future : _ready,
            'points.readSummary' => {'schemaVersion': 1, 'balance': 250},
            _ => throw StateError('Unexpected request: ${request.name}'),
          },
          bridgeError: (request) =>
              request.name == 'host.ready' && readyRequests == 1 && !timesOut
              ? const BridgeErrorBody(
                  code: 'host.unavailable',
                  message: 'Synthetic Ready failure',
                  retryable: true,
                )
              : null,
        );
        addTearDown(host.close);
        final session = host.session
          ..acceptHostCapabilities([
            ..._baseCapabilities,
            ..._pointsCapabilities,
          ]);
        final refresh = HostCapabilityRefresh(
          session,
          'synthetic-host',
          _baseCapabilities,
        );
        addTearDown(refresh.close);
        final overlay = OverlaySettingsModule(InMemoryOverlaySettingsAdapter());
        addTearDown(overlay.dispose);
        final points = PointsShopComposition(session, overlay);
        addTearDown(points.feature.onDispose!);
        const entryKey = Key('points-shop-entry');
        final entry = find.byKey(entryKey);
        final capsule = find.byKey(const Key('top-points-capsule'));

        await tester.pumpWidget(
          scopedApp(
            Scaffold(
              body: points.feature.appScopeBuilder!(
                Column(
                  children: [
                    PointsShopAvailabilityBuilder(
                      builder: (_, available) => available
                          ? const SizedBox(key: entryKey)
                          : const SizedBox(),
                    ),
                    PointsBalanceCapsule(source: points.balance),
                  ],
                ),
              ),
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pumpAndSettle();
        expect(entry, findsOneWidget);
        expect(capsule, findsOneWidget);

        // Hold the offline owner change to check retirement before host.ready,
        // on the same generation and connection as the visible online owner.
        final offline = Completer<bool>();
        final switching = session.runConnectionModeChange(() => offline.future);
        expect(session.hostCapabilities, _baseCapabilities.toSet());
        await tester.pumpAndSettle();
        expect(session.connectionModeChanging, isTrue);
        expect(readyRequests, 0);
        expect(entry, findsNothing);
        expect(capsule, findsNothing);

        offline.complete(true);
        await tester.pump();
        expect(readyRequests, 1);
        if (timesOut) await tester.pump(const Duration(seconds: 16));
        expect(await switching, isTrue);
        await tester.pump();
        if (timesOut) {
          lateReady.complete(_ready);
          await tester.pump();
        }
        expect(session.hostCapabilities, _baseCapabilities.toSet());
        expect(entry, findsNothing);
        expect(capsule, findsNothing);

        await refresh.refresh();
        await tester.pumpAndSettle();
        expect(readyRequests, 2);
        expect(session.hostCapabilities, containsAll(_pointsCapabilities));
        expect(entry, findsOneWidget);
        expect(capsule, findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
