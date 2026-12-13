// User feedback 11-23: the in-game menu keeps its own trading hall copy, so
// the Host's "preferences changed" signal must reach it while it is open
// (signal only: whatever the Host sends, the menu receives no body).
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

const _owner = BridgeAccountContext(environment: 'test', authority: 'test', subject: 'owner');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const primary = MethodChannel('test/preference-event');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('the preferences signal reaches an open menu without a body, and stops after retire', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(connection: pair.client, sessionGeneration: 3)
      ..acceptHostCapabilities(const {'marketplace.read', 'account.getCurrent'});
    pair.host.incoming.listen((request) => pair.host.send(BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          accountContext: request.name == 'account.getCurrent' ? _owner : null,
          payload: const {'schemaVersion': 1, 'state': 'signedIn'},
          status: 'ok',
        )));
    var sequence = 0;
    Future<void> event(String name, Map<String, Object?> payload) => pair.host.send(BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'event',
          name: name,
          sessionGeneration: session.activeGeneration,
          sequence: ++sequence,
          payload: payload,
        ));
    final published = <Map<dynamic, dynamic>>[];
    messenger.setMockMethodCallHandler(primary, (call) async {
      if (call.method == 'bridgeEvent') published.add(call.arguments as Map);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(primary, null));
    final relay = MenuBridgeRelay(session, mode: () => null, channel: primary);
    await relay.handle({'opening': 7, 'action': 'hello'}, opening: 7, isCurrent: () => true);

    await event('marketplace.preferencesChanged', {'schemaVersion': 1, 'favorites': [7]});
    await pumpEventQueue();
    expect(published, hasLength(1));
    final envelope = (jsonDecode(published.single['payload'] as String) as Map)['envelope'] as Map;
    expect(envelope['name'], 'marketplace.preferencesChanged');
    expect(envelope['payload'], isEmpty, reason: 'a signal only: no preference content reaches the menu');

    relay.retire();
    await event('marketplace.preferencesChanged', {'schemaVersion': 1});
    await pumpEventQueue();
    expect(published, hasLength(1));
  });
}
