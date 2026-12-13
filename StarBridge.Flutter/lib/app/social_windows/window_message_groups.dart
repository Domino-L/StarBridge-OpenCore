import 'window_generation.dart';

import 'dart:async';

import 'package:flutter/services.dart';

import '../../features/social_spaces/bridge_social_spaces.dart';
import '../../features/social_spaces/message_groups.dart';
import '../../features/social_spaces/group_unread_ledger.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_connection.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'social_window_ports.dart';

final class WindowGroupHints {
  WindowGroupHints(this.bridge, this.changed) {
    _events = bridge.session.events.listen((event) {
      if (event.name == 'socialSpaces.changed') {
        revision++;
        changed();
      }
    });
    bridge.session.hostCapabilityChanges.addListener(changed);
  }
  final BridgeSocialSpaces bridge;
  final void Function() changed;
  late final StreamSubscription<BridgeEnvelope> _events;
  int revision = 0;
  void dispose() {
    unawaited(_events.cancel());
    bridge.session.hostCapabilityChanges.removeListener(changed);
  }
}

/// A local lifecycle for the existing group widgets, with no Host transport or
/// account in this engine. Every business operation uses the window request.
final class WindowMessageGroups {
  WindowMessageGroups(
    WindowRequest request,
    int generation, {
    DateTime Function()? now,
    WindowGeneration? windowGeneration,
  }) {
    final guard = windowGeneration ?? WindowGeneration();
    session = BridgeClientSession(
      connection: _lifecycle,
      sessionGeneration: generation,
    )..acceptHostCapabilities([BridgeSocialSpaces.capability]);
    groups = MessageGroups(
      session,
      now: now,
      bridge: BridgeSocialSpaces(
        session,
        forward: (write, operation, fields) async {
          try {
            return await guard.guarded(
              () => request('groups', {
                'write': write,
                'operation': operation,
                'fields': fields,
              }),
            );
          } on WindowStaleResult {
            rethrow;
          } on PlatformException catch (e) {
            throw BridgeClientException(e.code);
          }
        },
      ),
    );
  }
  late final BridgeClientSession session;
  late final MessageGroups groups;
  final _lifecycle = _DisplayLifecycle();
  void openTarget(String? key) {
    groups.setFilter(MessagesFilter.groups);
    groups.openKey(key);
  }

  void refresh() {
    if (groups.chat.usable) _lifecycle.changed(session.activeGeneration);
  }

  void dispose() {
    groups.dispose();
    unawaited(session.close());
  }
}

final class _DisplayLifecycle implements BridgeConnection {
  final _events = StreamController<BridgeEnvelope>();
  int _sequence = 0;
  void changed(int generation) => _events.add(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: 'socialSpaces.changed',
      sessionGeneration: generation,
      sequence: ++_sequence,
      payload: const {'schemaVersion': 1},
    ),
  );
  @override
  Stream<BridgeEnvelope> get incoming => _events.stream;
  @override
  Future<void> send(BridgeEnvelope envelope) =>
      Future.error(StateError('Group operations must use the window request'));
  @override
  Future<void> close() async {
    unawaited(_events.close());
  }
}

/// Primary side: only ordinary group operations, never arbitrary Host calls.
Future<Object?> relayWindowGroup(
  BridgeSocialSpaces bridge,
  Map args, {
  bool Function()? current,
  WindowGeneration? windowGeneration,
}) async {
  final guard = windowGeneration ?? WindowGeneration();
  final operation = args['operation'];
  final fields = args['fields'];
  final write = args['write'] == true;
  const reads = {
    'list',
    'get',
    'history',
    'members',
    'invitations',
    'inviteCandidates',
    'applications',
  };
  const writes = {
    'send',
    'markRead',
    'create',
    'update',
    'invite',
    'decideInvitation',
    'decideApplication',
    'remove',
    'transfer',
    'leave',
    'close',
  };
  if (operation is! String ||
      !(write ? writes : reads).contains(operation) ||
      fields is! Map ||
      fields['kind'] != null && fields['kind'] != 'GROUP') {
    throw PlatformException(code: 'window.invalid');
  }
  final input = Map<String, Object?>.from(fields)
    ..remove('kind')
    ..remove('schemaVersion')
    ..remove('operation');
  final key = input.remove('spaceKey');
  if (key != null && (key is! String || key.isEmpty || key.length > 256)) {
    throw PlatformException(code: 'window.invalid');
  }
  final ref = key is String ? (kind: SocialSpaceKind.group, key: key) : null;
  final generation = bridge.session.activeGeneration;
  try {
    final result = await guard.guarded(
      () => (write ? bridge.write : bridge.read)(
        operation,
        (value) => value,
        ref: ref,
        kind: SocialSpaceKind.group,
        fields: input,
        current: current,
      ),
    );
    if (write &&
        operation == 'markRead' &&
        ref != null &&
        bridge.session.activeGeneration == generation) {
      GroupUnreadLedger.of(bridge.session).read(ref, through: readInt(result));
    }
    return result;
  } on BridgeClientException catch (e) {
    throw PlatformException(code: e.code);
  }
}
