import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/tools/catalog_page.dart';
import 'package:starbridge_flutter/features/tools/mission_records_port.dart';
import 'package:starbridge_flutter/features/tools/tools_feature.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'catalog_browse_test.dart' show app, size;
import 'catalog_samples.dart';

void main() {
  testWidgets('the tools mission catalog hides records on a closed session', (
    tester,
  ) async {
    size(tester, 1440);
    final session = (await tester.runAsync(() async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      await session.close();
      await pair.host.close();
      return session;
    }))!;
    expect(session.isClosed, isTrue);

    final features = createToolsFeatures(
      createCatalog: SampleCatalogPort.new,
      createMissionRecords: () => openMissionRecords(session, null),
    );
    final tools = features.singleWhere((feature) => feature.route == '/tools');
    addTearDown(() => tools.onDispose?.call());
    final missions = features.singleWhere(
      (feature) => feature.route == '/tools/missions',
    );

    await tester.pumpWidget(app(Builder(builder: missions.buildDestination)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(find.byType(CatalogPage), findsOneWidget);
    expect(find.byKey(const Key('mission-record-entry')), findsNothing);
  });
}
