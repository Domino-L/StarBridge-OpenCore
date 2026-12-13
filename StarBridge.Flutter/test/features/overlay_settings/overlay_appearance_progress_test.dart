import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_appearance_progress.dart';
import 'package:starbridge_flutter/features/overlay_settings/bridge_overlay_workspace_adapter.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

Map<String, Object?> receipt({
  int? total,
  String state = 'ready',
  String id = 'Fixture',
}) => {
  'schemaVersion': 1,
  'appearanceId': id,
  'state': state,
  'confirmedUsageMs': total,
  'items': [
    {
      'id': 'gift',
      'label': {'zhCN': '初始物件', 'zhTW': '初始物件', 'en': 'Included item'},
      'requiredUsageMs': 0,
      'remainingMs': 0,
      'owned': true,
    },
    {
      'id': 'later',
      'label': {'zhCN': '后续物件', 'zhTW': '後續物件', 'en': 'Later item'},
      'requiredUsageMs': 60000,
      'remainingMs': total == null ? null : (60000 - total).clamp(0, 60000),
      'owned': total != null && total >= 60000,
    },
  ],
};
OverlayAppearanceProgress parse(Map<String, Object?> value) =>
    OverlayAppearanceProgress.fromMap(
      value,
      appearanceId: value['appearanceId'] as String,
    );

void main() {
  test(
    'bounded immutable readonly receipt keeps unknown distinct from zero',
    () {
      final input = receipt(state: 'accountSyncPending');
      final value = parse(input);
      (input['items'] as List).clear();
      expect(value.confirmedUsageMs, isNull);
      expect(value.items.length, 2);
      expect(value.items.first.owned, isTrue);
      expect(value.items.last.owned, isFalse);
      expect(value.items.last.remainingMs, isNull);
      expect(() => value.items.clear(), throwsUnsupportedError);
      expect(parse(receipt(total: 0)).confirmedUsageMs, 0);
      expect(parse(receipt(total: 60000)).items.last.owned, isTrue);
      for (final mutate in <void Function(Map<String, Object?>)>[
        (m) => m['schemaVersion'] = 1.0,
        (m) => m['schemaVersion'] = 2,
        (m) => m['state'] = 'bogus',
        (m) => m['accountId'] = 'injected',
        (m) => m['confirmedUsageMs'] = -1,
        (m) => m['confirmedUsageMs'] = 9007199254740992,
        (m) => m['confirmedUsageMs'] = 0.5,
        (m) => (m['items'] as List)[1]['owned'] = true,
        (m) => (m['items'] as List)[1]['remainingMs'] = 0,
        (m) => (m['items'] as List)[1]['id'] = 'gift',
        (m) => (m['items'] as List)[1]['equip'] = 'command',
        (m) => m['items'] = [],
        (m) {
          m['state'] = 'signedOut';
          m['confirmedUsageMs'] = 0;
        },
      ]) {
        final bad = receipt(state: 'accountSyncPending');
        mutate(bad);
        expect(() => parse(bad), throwsFormatException);
      }
      expect(
        () =>
            OverlayAppearanceProgress.fromMap(receipt(), appearanceId: 'Other'),
        throwsFormatException,
      );
    },
  );

  test('real Bridge adapter sends only readonly identity and invalidates on account change', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    )..acceptHostCapabilities(['overlay.appearanceProgress']);
    final requests = <BridgeEnvelope>[];
    bool hold = false;
    final sub = pair.host.incoming.listen((request) {
      if (request.messageType != 'request') return;
      requests.add(request);
      if (!hold) {
        unawaited(
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: request.sessionGeneration,
              status: 'ok',
              payload: receipt(total: 15000),
            ),
          ),
        );
      }
    });
    final adapter = BridgeOverlayWorkspaceAdapter(session);
    var changed = 0;
    final owners = adapter.appearanceOwnerChanges.listen((_) => changed++);
    try {
      expect(
        (await adapter.readAppearanceProgress('Fixture')).confirmedUsageMs,
        15000,
      );
      expect(requests.single.name, 'overlay.appearanceProgress.read');
      expect(requests.single.payload, {
        'schemaVersion': 1,
        'appearanceId': 'Fixture',
      });
      expect(requests.single.accountContext, isNull);
      expect(
        () => session.request('overlay.appearanceProgress.report'),
        throwsA(isA<BridgeAccountContextRequiredException>()),
      );
      hold = true;
      final pending = adapter.readAppearanceProgress('Fixture');
      final stale = expectLater(
        pending,
        throwsA(isA<BridgeStaleGenerationException>()),
      );
      await Future<void>.delayed(Duration.zero);
      await pair.host.send(
        const BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'event',
          name: 'account.changed',
          sessionGeneration: 2,
          sequence: 1,
          payload: {'schemaVersion': 1},
        ),
      );
      await stale;
      await Future<void>.delayed(Duration.zero);
      expect(changed, 1);
      session.acceptHostCapabilities([]);
      expect(adapter.supportsAppearanceProgress, isFalse);
      expect(() => adapter.readAppearanceProgress('Fixture'), throwsStateError);
      expect(requests.every((r) => r.name.endsWith('.read')), isTrue);
    } finally {
      await owners.cancel();
      await sub.cancel();
      await session.close();
      await pair.host.close();
    }
  });
}
