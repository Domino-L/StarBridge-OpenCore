import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/features/tools/blueprint_records_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'catalog_bridge_test.dart' show Mode;

const owner = BridgeAccountContext(
  environment: 'fixture',
  authority: 'synthetic',
  subject: 'record-test',
);

void main() {
  test('Host wire shape, owner, capabilities and mapped errors with no catalog RPC', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    session.acceptHostCapabilities([
      'blueprintRecords.read',
      'blueprintRecords.import',
    ]);
    final mode = Mode(away: ConnectionModeState.offline),
        port = BridgeBlueprintRecordsPort(session, mode);
    final requests = <BridgeEnvelope>[];
    String? failure;
    final listener = pair.host.incoming.listen((r) {
      requests.add(r);
      unawaited(
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: r.name,
            correlationId: r.correlationId,
            sessionGeneration: r.sessionGeneration,
            accountContext: mode.online ? owner : null,
            status: failure == null ? 'ok' : 'error',
            payload: {
              if (r.name == 'account.getCurrent' ||
                  r.name == 'blueprintRecords.read')
                'schemaVersion': 1,
              if (r.name == 'account.getCurrent')
                'state': mode.online ? 'signedIn' : 'signedOut',
            },
            error: failure == null
                ? null
                : BridgeErrorBody(
                    code: failure,
                    message: 'Synthetic',
                    retryable: false,
                  ),
          ),
        ),
      );
    });
    try {
      for (final op in ['read', 'importStart', 'importRead', 'importCancel']) {
        await port.request(
          op,
          op == 'importRead' || op == 'importCancel'
              ? {'scanId': '00000000000000000000000000000001'}
              : {},
        );
      }
      expect(requests.map((r) => r.name), [
        'account.getCurrent',
        'blueprintRecords.read',
        'blueprintRecords.importStart',
        'blueprintRecords.importRead',
        'blueprintRecords.importCancel',
      ]);
      expect(
        requests
            .skip(1)
            .every((r) => r.accountContext?.subject == owner.subject),
        isTrue,
      );
      expect(requests.every((r) => r.payload['schemaVersion'] == 1), isTrue);
      expect(requests[3].payload, {
        'schemaVersion': 1,
        'scanId': '00000000000000000000000000000001',
      });
      failure = 'blueprintRecords.busy';
      await expectLater(
        port.request('importStart'),
        throwsA(
          isA<BlueprintRecordsFailure>().having((e) => e.code, 'code', failure),
        ),
      );
      final count = requests.length;
      await mode.enterOffline();
      failure = null;
      await port.request('read');
      expect(requests.last.name, 'blueprintRecords.read');
      expect(requests.length, greaterThan(count));
      expect(requests.last.accountContext, isNull);
    } finally {
      port.dispose();
      mode.dispose();
      await listener.cancel();
      await session.close();
      await pair.host.close();
    }
  });

  test('old Host never issues even an account read', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final mode = Mode(away: ConnectionModeState.offline),
        port = BridgeBlueprintRecordsPort(session, mode);
    final requests = <BridgeEnvelope>[];
    final listener = pair.host.incoming.listen(requests.add);
    try {
      expect(port.supported, isFalse);
      await expectLater(
        port.request('read'),
        throwsA(isA<BlueprintRecordsFailure>()),
      );
      expect(requests, isEmpty);
    } finally {
      port.dispose();
      mode.dispose();
      await listener.cancel();
      await session.close();
      await pair.host.close();
    }
  });
}
