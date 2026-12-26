import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/game_telemetry_composition.dart';
import 'package:starbridge_flutter/features/game_log/bridge_game_telemetry.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_status.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

/// Records requests and never answers; close releases nothing pending.
class _Recorder implements BridgeConnection {
  final sent = <String>[];
  final _incoming = StreamController<BridgeEnvelope>();

  @override
  Stream<BridgeEnvelope> get incoming => _incoming.stream;

  @override
  Future<void> send(BridgeEnvelope envelope) async => sent.add(envelope.name);

  @override
  Future<void> close() async => unawaited(_incoming.close());
}

/// Answers only while [answer] is set; everything else stays pending.
class _Answering extends _Recorder {
  Map<String, Object?>? answer;

  @override
  Future<void> send(BridgeEnvelope envelope) async {
    await super.send(envelope);
    final payload = answer;
    if (payload == null) return;
    _incoming.add(
      BridgeEnvelope(
        protocolVersion: envelope.protocolVersion,
        messageType: 'response',
        name: envelope.name,
        correlationId: envelope.correlationId,
        sessionGeneration: envelope.sessionGeneration,
        status: 'ok',
        payload: payload,
      ),
    );
  }
}

void main() {
  const payload = <String, Object?>{
    'schemaVersion': 1,
    'status': 'serviceOff',
    'unreadableSince': '2026-12-18T12:34:56.1234567Z',
    'showHomeNotice': true,
    'inGameHint': false,
    'achievementsByTelemetry': true,
    'gameTelemetryKnownOn': true,
  };

  test('maps all Host states and keeps the Host notice decision', () {
    const mapping = {
      'gameNotRunning': GameTelemetryStatus.gameNotRunning,
      'noPassphrase': GameTelemetryStatus.serviceOff,
      'serviceOff': GameTelemetryStatus.serviceOff,
      'passphraseRejected': GameTelemetryStatus.passphraseChanged,
      'unavailable': GameTelemetryStatus.stale,
      'connecting': GameTelemetryStatus.connecting,
      'connected': GameTelemetryStatus.connected,
      'stale': GameTelemetryStatus.stale,
    };
    for (final entry in mapping.entries) {
      final clear = entry.key == 'connected' || entry.key == 'gameNotRunning';
      final state = BridgeGameTelemetry.parse({
        ...payload,
        'status': entry.key,
        if (clear) 'unreadableSince': null,
        'showHomeNotice': !clear,
      });
      expect(state.status, entry.value);
      expect(state.inGameHint, isFalse);
      expect(state.achievementsByTelemetry, isTrue);
      expect(state.showHomeNotice, !clear);
      expect(state.gameTelemetryKnownOn, isTrue);
    }
  });

  test('rejects unknown or missing keys, wrong types and invalid UTC', () {
    for (final invalid in [
      for (final key in payload.keys) {...payload}..remove(key),
      {...payload, 'vehicle': 'unexpected'},
      {...payload, 'schemaVersion': 2},
      {...payload, 'schemaVersion': 1.0},
      {...payload, 'status': 'other'},
      {...payload, 'showHomeNotice': 1},
      {...payload, 'inGameHint': null},
      {...payload, 'achievementsByTelemetry': 'true'},
      {...payload, 'gameTelemetryKnownOn': null},
      {...payload, 'unreadableSince': null},
      {...payload, 'unreadableSince': '2026-13-18T12:34:56Z'},
      {...payload, 'unreadableSince': '2026-12-18T12:34:56'},
      {...payload, 'status': 'connected', 'unreadableSince': null},
    ]) {
      expect(() => BridgeGameTelemetry.parse(invalid), throwsFormatException);
    }
  });

  test('building the shared port sends nothing until someone reads the state', () async {
    // 0751 bf4ff5ffe: the registry built the port eagerly, so every composed
    // app left a 15 s getStatus timeout behind (image maintenance, menu settings).
    final connection = _Recorder();
    final session = BridgeClientSession(connection: connection, sessionGeneration: 1);
    final composition = GameTelemetryComposition(session);
    final port = composition.port!;
    await pumpEventQueue();
    expect(connection.sent, isEmpty);

    void listener() {}
    port.state.addListener(listener);
    await pumpEventQueue();
    expect(connection.sent, ['gameTelemetry.getStatus']);
    port.state.removeListener(listener);

    composition.dispose();
    await session.close();
  });

  test('an account change keeps device settings while the Host answers', () async {
    final connection = _Answering()
      ..answer = {...payload, 'achievementsByTelemetry': false};
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 1,
    );
    final telemetry = BridgeGameTelemetry(session);
    final state = telemetry.state;
    await pumpEventQueue();
    expect(state.value.gameTelemetryKnownOn, isTrue);
    expect(state.value.showHomeNotice, isTrue);

    // The Host has not answered for the new account yet.
    connection.answer = null;
    session.advanceGeneration(2);
    await pumpEventQueue();
    expect(state.value.gameTelemetryKnownOn, isTrue);
    expect(state.value.achievementsByTelemetry, isFalse);
    expect(state.value.inGameHint, isFalse);
    expect(state.value.showHomeNotice, isFalse);
    expect(state.value.status, GameTelemetryStatus.gameNotRunning);

    // The Host's own answer still wins.
    connection.answer = {...payload, 'gameTelemetryKnownOn': false};
    session.advanceGeneration(3);
    await pumpEventQueue();
    expect(state.value.gameTelemetryKnownOn, isFalse);

    telemetry.dispose();
    await session.close();
  });
}
