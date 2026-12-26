import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/bridge_manual_presence.dart';
import 'package:starbridge_flutter/features/communities/community_logs_port.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_local_history_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_local_statistics_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/local_history_port.dart';
import 'package:starbridge_flutter/features/onboarding/local_statistics_port.dart';
import 'package:starbridge_flutter/features/settings/bridge_data_location.dart';
import 'package:starbridge_flutter/features/settings/bridge_data_location_result.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

// Each fixture is the Host wire from the real bridge serializer, checked by
// the Host test "Bridge null fields stay on the wire ...": "empty" carries
// null values, "filled" none. The Host used to omit null keys, which these
// strict readers reject (bridge null-field audit, user 11-23).
const _fixtures = 'test/fixtures/bridge-null-fields';

Map<String, Object?> _fixture(String name, String state) =>
    ((jsonDecode(File('$_fixtures/$name.json').readAsStringSync())
                as Map)[state]
            as Map)
        .cast<String, Object?>();

// The wire before the fix: every null key left out, nested rows included.
Object? _withoutNulls(Object? value) => switch (value) {
  final Map map => {
    for (final entry in map.entries)
      if (entry.value != null) entry.key as String: _withoutNulls(entry.value),
  },
  final List list => [for (final item in list) _withoutNulls(item)],
  _ => value,
};

const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'first',
);

/// A session whose Host answers every request with [payload].
BridgeClientSession _session(
  Map<String, Object?> Function() payload, {
  Set<String> capabilities = const {},
}) {
  final pair = InMemoryBridgeConnection.createPair();
  pair.host.incoming.listen((request) async {
    if (request.messageType != 'request') return;
    await pair.host.send(
      BridgeEnvelope(
        protocolVersion: request.protocolVersion,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: request.accountContext,
        status: 'ok',
        payload: payload(),
      ),
    );
  });
  return BridgeClientSession(connection: pair.client, sessionGeneration: 1)
    ..acceptHostCapabilities(capabilities);
}

void main() {
  test('local statistics choice keeps its null choice fields', () {
    final empty = LocalStatisticsWire.parse(
      _fixture('local-statistics-choice', 'empty'),
    );
    expect(empty.state, LocalStatisticsState.inactive);
    expect(empty.choiceKey, isNull);
    final filled = LocalStatisticsWire.parse(
      _fixture('local-statistics-choice', 'filled'),
    );
    expect(filled.state, LocalStatisticsState.choiceRequired);
    expect(filled.choiceKey, '00000000000000000000000000000001');
    expect(
      () => LocalStatisticsWire.parse(
        (_withoutNulls(_fixture('local-statistics-choice', 'empty')) as Map)
            .cast<String, Object?>(),
      ),
      throwsFormatException,
    );
  });

  test('local history keeps all fifteen keys', () {
    final empty = LocalHistoryWire.parse(
      _fixture('local-statistics-history', 'empty'),
    );
    expect(empty.state, LocalHistoryState.recordingRequired);
    expect(empty.scanId, isNull);
    final filled = LocalHistoryWire.parse(
      _fixture('local-statistics-history', 'filled'),
    );
    expect(filled.state, LocalHistoryState.imported);
    expect(filled.importedSeconds, 3600);
    expect(filled.importedAt, DateTime.parse('2026-01-01T00:00:00+00:00'));
    expect(
      () => LocalHistoryWire.parse(
        (_withoutNulls(_fixture('local-statistics-history', 'filled')) as Map)
            .cast<String, Object?>(),
      ),
      throwsFormatException,
    );
  });

  test('local reset preview keeps a null reset id', () async {
    var state = 'empty';
    final session = _session(
      () => _fixture('local-statistics-reset', state),
      capabilities: {
        BridgeLocalHistoryAdapter.capability,
        BridgeLocalHistoryAdapter.resetCapability,
      },
    );
    addTearDown(session.close);
    final adapter = BridgeLocalHistoryAdapter(session);
    final empty = await adapter.previewReset();
    expect(empty.state, 'empty');
    expect(empty.resetId, isNull);
    state = 'filled';
    final filled = await adapter.previewReset();
    expect(filled.state, 'ready');
    expect(filled.resetId, '00000000000000000000000000000001');
    expect(filled.seconds, 3605);
  });

  test('data location result and choice keep their null fields', () async {
    var state = 'empty';
    var name = 'data-location-result';
    final session = _session(
      () => _fixture(name, state),
      capabilities: {
        'dataLocation.chooseMigration',
        'dataLocation.confirmMigration',
      },
    );
    addTearDown(session.close);
    expect(await BridgeDataLocationResult(session).read(), isNull);
    state = 'filled';
    final result = await BridgeDataLocationResult(session).read();
    expect(result!.nonce, '00000000000000000000000000000001');
    expect(result.destination, r'D:\StarBridge\data');

    name = 'data-location-choose';
    state = 'empty';
    expect(await BridgeDataLocation(session).chooseMigration(), isNull);
    state = 'filled';
    final choice = await BridgeDataLocation(session).chooseMigration();
    expect(choice!.ticket, '00000000000000000000000000000001');
    expect(choice.source, r'C:\StarBridge\source');
  });

  test('data location without null keys is rejected (the old wire)', () async {
    final session = _session(
      () => (_withoutNulls(_fixture('data-location-result', 'empty')) as Map)
          .cast<String, Object?>(),
    );
    addTearDown(session.close);
    await expectLater(
      BridgeDataLocationResult(session).read(),
      throwsA(isA<BridgeFormatException>()),
    );
    final choose = _session(
      () => (_withoutNulls(_fixture('data-location-choose', 'empty')) as Map)
          .cast<String, Object?>(),
      capabilities: {
        'dataLocation.chooseMigration',
        'dataLocation.confirmMigration',
      },
    );
    addTearDown(choose.close);
    await expectLater(
      BridgeDataLocation(choose).chooseMigration(),
      throwsA(isA<BridgeFormatException>()),
    );
  });

  test('local reset without null keys is rejected (the old wire)', () async {
    final session = _session(
      () => (_withoutNulls(_fixture('local-statistics-reset', 'empty')) as Map)
          .cast<String, Object?>(),
      capabilities: {
        BridgeLocalHistoryAdapter.capability,
        BridgeLocalHistoryAdapter.resetCapability,
      },
    );
    addTearDown(session.close);
    await expectLater(
      BridgeLocalHistoryAdapter(session).previewReset(),
      throwsStateError,
    );
  });

  test(
    'presence without realtimeStatus loses realtime authority (the old wire)',
    () async {
      final session = _session(() {
        return _fixture('presence-read', 'empty')
          ..remove('realtimeStatus')
          ..remove('networkTakeover');
      });
      addTearDown(session.close);
      final account = ValueNotifier(
        const PresenceAccountScope(
          generation: 1,
          account: _owner,
          available: true,
        ),
      );
      final source = BridgeManualPresence(session, account);
      addTearDown(source.dispose);
      for (var turn = 0; turn < 20 && !source.value.canChange; turn++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(source.value.canChange, isTrue, reason: 'the reply was read');
      expect(source.value.hasRealtimeAuthority, isFalse);
    },
  );

  for (final state in ['empty', 'filled']) {
    test('presence keeps realtime authority with a $state status', () async {
      final session = _session(() => _fixture('presence-read', state));
      addTearDown(session.close);
      final account = ValueNotifier(
        const PresenceAccountScope(
          generation: 1,
          account: _owner,
          available: true,
        ),
      );
      final source = BridgeManualPresence(session, account);
      addTearDown(source.dispose);
      for (var turn = 0; turn < 20 && !source.value.canChange; turn++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(source.value.hasRealtimeAuthority, isTrue);
      expect(source.value.realtimeStatus, state == 'empty' ? isNull : 1);
      expect(source.value.networkTakeover, isFalse);
    });
  }

  test('community log rows keep unknown times as null', () {
    final empty = CommunityLogPage.parse(_fixture('community-logs', 'empty'));
    expect(empty.items.single.timestamp, isNull);
    expect(empty.items.single.endTimestamp, isNull);
    final filled = CommunityLogPage.parse(_fixture('community-logs', 'filled'));
    expect(
      filled.items.single.timestamp,
      DateTime.parse('2026-09-06T12:00:00+00:00'),
    );
    expect(
      () => CommunityLogPage.parse(
        (_withoutNulls(_fixture('community-logs', 'empty')) as Map)
            .cast<String, Object?>(),
      ),
      throwsFormatException,
    );
  });
}
