import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_overview_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_overview_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_overview_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_overview_section.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'official_fleet_runtime_members_test.dart' show connectedPage, query;
import 'polish_evidence_refresh_test.dart' show app;

class _Host {
  _Host({required this.available, bool supported = true}) {
    session.acceptHostCapabilities([if (supported) 'officialFleet.connectedMembers']);
    listener = pair.host.incoming.listen((request) async {
      if (request.name == 'bridge.cancel') return;
      names.add(request.name);
      await pair.host.send(BridgeEnvelope(
        protocolVersion: 1, messageType: 'response', name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: const BridgeAccountContext(
          environment: 'fixture', authority: 'scm', subject: 'synthetic',
        ),
        status: 'ok',
        payload: request.name == 'account.getCurrent'
            ? {'schemaVersion': 1, 'state': 'signedIn'}
            : available ? connectedPage() : {
                'schemaVersion': 1, 'sourceRef': query.sourceRef,
                'availability': 'unavailable',
              },
      ));
    });
  }
  bool available;
  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(connection: pair.client, sessionGeneration: 1);
  late final StreamSubscription<BridgeEnvelope> listener;
  final names = <String>[];
  Future<void> close() async {
    await listener.cancel();
    await session.close();
    await pair.host.close();
  }
}

void main() {
  for (final available in [true, false]) {
    testWidgets('overview reads r54 only; availability $available', (tester) async {
      late _Host host;
      late OfficialFleetOverviewModule module;
      await tester.runAsync(() async {
        host = _Host(available: available);
        module = createOfficialFleetOverviewModule(BridgeOfficialFleetOverviewAdapter(host.session));
        await module.open(query.sourceRef);
      });
      await tester.pumpWidget(app(SingleChildScrollView(child: OfficialFleetOverviewSection(
        sourceRef: query.sourceRef, module: module, onOpenSection: (_) {},
      ))));
      await tester.pump();
      if (available) {
        expect(find.text('61'), findsOneWidget);
        expect(find.text('30'), findsOneWidget);
        expect(find.text('只统计 0.7.4 及以上版本在线的成员'), findsOneWidget);
        expect(find.text('官网成员'), findsNothing);
        expect(find.text('可请求舰船'), findsNothing);
        expect(find.text('当前公告'), findsNothing);
        expect(find.text('需要处理'), findsNothing);
        // A failed refresh removes former counts instead of retaining them.
        await tester.runAsync(() async {
          host.available = false;
          await module.refresh();
        });
        await tester.pump();
        expect(find.text('61'), findsNothing);
      }
      expect(find.byKey(const Key('official-fleet-overview-unavailable')), findsOneWidget);
      expect(host.names.toSet(), {'account.getCurrent', 'officialFleet.getConnectedMembers'});
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        module.dispose();
        await host.close();
      });
    });
  }
  testWidgets('old Host keeps unavailable without directory fallback', (tester) async {
    await tester.runAsync(() async {
      final host = _Host(available: true, supported: false);
      final adapter = BridgeOfficialFleetOverviewAdapter(host.session);
      final result = await adapter.read(query.sourceRef);
      expect(result.availability, OfficialFleetOverviewAvailability.unavailable);
      expect(host.names, isEmpty);
      await adapter.close();
      await host.close();
    });
  });
}
