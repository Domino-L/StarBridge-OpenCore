import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/game_log/bridge_contract_records.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

final _at = DateTime.utc(2026, 12, 7, 12);
void main() {
  for (final wrongOwner in [false, true]) {
    test('bridge validates account ownership: wrong=$wrongOwner', () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      session.acceptHostCapabilities([BridgeContractRecords.capability]);
      const owner = BridgeAccountContext(
        environment: 'test',
        authority: 'legacy',
        subject: 'synthetic-owner',
      );
      const other = BridgeAccountContext(
        environment: 'test',
        authority: 'legacy',
        subject: 'synthetic-other',
      );
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen((r) {
        requests.add(r);
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: r.name,
            correlationId: r.correlationId,
            sessionGeneration: 1,
            status: 'ok',
            accountContext: r.name == 'account.getCurrent' || !wrongOwner
                ? owner
                : other,
            payload: r.name == 'account.getCurrent'
                ? {'schemaVersion': 1, 'state': 'legacySignedIn'}
                : {
                    'schemaVersion': 1,
                    'state': 'ready',
                    'items': [
                      {
                        'kind': 'ContractShareAccepted',
                        'createdAt': _at.toIso8601String(),
                        'count': 2,
                        'contractTitle': '护航',
                        'displayName': 'Pilot',
                        'elapsedSeconds': null,
                        'joined': false,
                        'previousSeconds': null,
                      },
                    ],
                  },
          ),
        );
      });
      addTearDown(() async {
        await subscription.cancel();
        await session.close();
        await pair.host.close();
      });
      final view = await BridgeContractRecords(session).read();
      expect(view.state, wrongOwner ? 'accountChanged' : 'ready');
      expect(view.items, hasLength(wrongOwner ? 0 : 1));
      expect(requests.map((r) => r.name), [
        'account.getCurrent',
        BridgeContractRecords.capability,
      ]);
      expect(requests.last.accountContext?.subject, owner.subject);
      if (!wrongOwner) {
        expect(view.items.single.count, 2);
        expect(view.items.single.contractTitle, '护航');
      }
    });
  }
}
