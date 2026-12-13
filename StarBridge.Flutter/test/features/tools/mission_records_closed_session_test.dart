import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/tools/mission_records_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

/// The tools page's records port (recent catalogue, records) is created on
/// first open; after the session has closed (sign-out, reconnect, exit) it
/// must give none instead of registering on the closed session, which
/// throws BridgeDisconnectedException.
void main() {
  test(
    'an open session gives a port; a closed one gives none, no throw',
    () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      final port = openMissionRecords(session, null);
      expect(port, isA<BridgeMissionRecordsPort>());
      port!.dispose();

      await session.close();
      await pair.host.close();
      expect(session.isClosed, isTrue);
      expect(openMissionRecords(session, null), isNull);
    },
  );

  // The hazard itself, independent of the fix: registering a records port
  // on a session that has closed throws.
  test('a port built directly on a closed session throws', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    await session.close();
    await pair.host.close();
    expect(
      () => BridgeMissionRecordsPort(session, null),
      throwsA(isA<BridgeDisconnectedException>()),
    );
  });
}
