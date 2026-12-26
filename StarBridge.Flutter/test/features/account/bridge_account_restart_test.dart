import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/account/account_restart.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  test('the restart request carries no account and needs a clear yes', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    addTearDown(session.close);
    final requests = <BridgeEnvelope>[];
    var payload = <String, Object?>{'schemaVersion': 1, 'accepted': true};
    final host = pair.host.incoming.listen((request) {
      requests.add(request);
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          status: 'ok',
          payload: payload,
        ),
      );
    });
    addTearDown(host.cancel);
    final restart = BridgeAccountRestart(session);

    expect(restart.available, isFalse);
    session.acceptHostCapabilities(['application.restart.v1']);
    expect(restart.available, isTrue);

    await restart.prepare();
    expect(requests.single.name, 'application.restart');
    expect(requests.single.payload, {'schemaVersion': 1});
    expect(requests.single.accountContext, isNull);

    for (final wrong in <Map<String, Object?>>[
      {'schemaVersion': 1, 'accepted': false},
      {'schemaVersion': 2, 'accepted': true},
      {'schemaVersion': 1, 'accepted': true, 'path': 'x'},
    ]) {
      payload = wrong;
      await expectLater(
        restart.prepare(),
        throwsA(isA<BridgeFormatException>()),
      );
    }
  });
}
