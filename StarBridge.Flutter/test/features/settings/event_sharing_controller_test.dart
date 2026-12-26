import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  test('room sharing can be turned off after organizations moved', () async {
    final h = Harness()..targetsFailure = 'service.retired';
    addTearDown(h.close);
    const on = EventSharingChoice(enabled: true, selectedTypes: 1);
    h.snapshot = {
      ...h.snapshot,
      'revision': 1,
      'operationId': '0123456789abcdef0123456789abcdef',
      'appliedAt': '2026-12-01T00:00:00Z',
      'publicationEnabled': true,
      'settings': {
        'room': on.toJson(),
        'communities': [
          {'code': 'A', 'joinedAt': Harness.joined, 'choice': on.toJson()},
        ],
      },
    };
    await h.controller.refresh();
    await h.ready();
    expect(h.controller.targets!.communities, isEmpty);
    expect(h.controller.choice(null), on);
    expect(
      await h.controller.saveChoices({
        null: const EventSharingChoice(enabled: false, selectedTypes: 1),
      }),
      isTrue,
    );
    expect(h.writes.single.payload['publicationEnabled'], isFalse);

    // Any other failure still keeps the settings closed.
    h.targetsFailure = 'bridge.unavailable';
    await h.controller.refresh();
    expect(h.controller.error, 'bridge.unavailable');
    expect(h.controller.canEdit, isFalse);
  });
  test('CONSENT-STATE #39: consent rejection reads back the narrowed event snapshot', () async {
    final h = Harness();
    addTearDown(h.close);
    await h.ready();
    const on = EventSharingChoice(enabled: true, selectedTypes: 1);
    const off = EventSharingChoice(enabled: false, selectedTypes: 1);
    await h.controller.saveChoices({null: on});
    h.failSave = true;
    h.failCode = 'privacy_local.sharing_paused';
    h.beforeSave = () async {
      final settings = h.snapshot['settings'] as Map;
      h.snapshot = {
        ...h.snapshot,
        'revision': 2,
        'publicationEnabled': false,
        'settings': {...settings, 'room': off.toJson()},
      };
    };
    expect(await h.controller.saveChoices({null: off, 'A': on}), isFalse);
    expect(h.controller.choice(null), off);
    expect(h.controller.choice('A').effectiveTypes, 0);
    expect(h.controller.error, 'privacy_local.sharing_paused');
    expect(h.controller.canEdit, isTrue);
    expect(h.writes, hasLength(2));
  });
  test(
    'CONSENT-STATE #39: mixed event receipt accepts two revisions',
    () async {
      final h = Harness()..revisionStep = 2;
      addTearDown(h.close);
      await h.ready();
      expect(
        await h.controller.saveChoices({
          'A': const EventSharingChoice(enabled: true, selectedTypes: 1),
        }),
        isTrue,
      );
      expect(h.controller.snapshot!['revision'], 2);
      expect(h.controller.error, isNull);
    },
  );
  test('CONSENT-STATE #28: explicit event save cannot reuse an in-flight directory', () async {
    final h = Harness();
    addTearDown(h.close);
    await h.ready();
    final entered = Completer<void>();
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    eventExplicitSave[h.session] = (_, choices, save) async {
      h.beforeTargetsReply = () {
        h.beforeTargetsReply = null;
        entered.complete();
        return release.future;
      };
      unawaited(h.controller.refresh());
      await entered.future;
      h.joinedAt = '2026-10-01T00:00:00Z';
      final result = save((_) {}, () => true);
      release.complete();
      return result;
    };

    expect(
      await h.controller.saveChoices({
        'B': const EventSharingChoice(enabled: true, selectedTypes: 1),
      }),
      isFalse,
    );
    expect(h.writes, isEmpty);
    expect(h.controller.targets!.communities.last.joinedAt, h.joinedAt);
  });

  test('joined event choice is independent, membership-bound and skips an already-confirmed retry', () async {
    final h = Harness();
    addTearDown(h.close);
    await h.ready();
    final target = CommunitySharingTarget(
      code: 'B',
      name: 'B',
      joinedAt: Harness.joined,
    );
    expect(h.controller.hasCommunityChoice(target), isFalse);
    const all = EventSharingChoice(
      enabled: true,
      selectedTypes: EventSharingChoice.allTypes,
    );
    expect(await h.controller.saveJoinedCommunityChoice(target, all), isTrue);
    expect(h.controller.choice('B'), all);
    expect(h.controller.choice('A').enabled, isFalse);
    expect(h.controller.choice(null).enabled, isFalse);
    expect(await h.controller.saveJoinedCommunityChoice(target, all), isTrue);
    expect(h.writes.length, 1);
    await h.controller.change(
      'B',
      const EventSharingChoice(enabled: false, selectedTypes: 8),
    );
    expect(h.controller.hasCommunityChoice(target), isTrue);
    expect(h.controller.choice('B').enabled, isFalse);
    h.joinedAt = '2026-09-14T00:00:00.0000001+00:00';
    expect(await h.controller.saveJoinedCommunityChoice(target, all), isFalse);
    expect(h.writes.length, 2);
  });
  test(
    'single CAS save keeps other scopes and exact membership timestamp',
    () async {
      final h = Harness();
      addTearDown(h.close);
      await h.ready();
      expect(h.controller.choice(null).enabled, isFalse);
      await h.controller.change(
        'A',
        const EventSharingChoice(enabled: true, selectedTypes: 32),
      );
      expect(h.writes.length, 1);
      final write = h.writes.single.payload;
      expect(write['expectedRevision'], 0);
      final settings = write['settings'] as Map;
      expect(settings['room'], {'enabled': false, 'selectedTypes': 47});
      final rows = settings['communities'] as List;
      expect(rows[0]['joinedAt'], Harness.joined);
      expect(rows[1]['choice'], {'enabled': false, 'selectedTypes': 47});
      expect(h.controller.choice('A').selectedTypes, 32);
      expect(h.controller.snapshot!['revision'], 1);
    },
  );
  test(
    'changed account without event cannot write previous account settings',
    () async {
      final h = Harness();
      addTearDown(h.close);
      await h.ready();
      h.subject = 'other-synthetic-owner';
      await h.controller.change(
        null,
        const EventSharingChoice(enabled: true, selectedTypes: 1),
      );
      expect(h.writes, isEmpty);
      expect(h.controller.snapshot, isNull);
      expect(h.controller.error, 'events.account_changed');
      await h.controller.refresh();
      expect(h.controller.canEdit, isTrue);
    },
  );
  test(
    'uncertain write keeps displayed settings and never replays on read',
    () async {
      final h = Harness();
      addTearDown(h.close);
      await h.ready();
      h.failSave = true;
      await h.controller.change(
        null,
        const EventSharingChoice(enabled: true, selectedTypes: 1),
      );
      expect(h.controller.snapshot!['revision'], 0);
      expect(h.controller.canEdit, isFalse);
      await h.controller.refresh();
      expect(h.writes.length, 1);
      expect(h.controller.canEdit, isTrue);
    },
  );
  test('rejoining does not reuse an old membership grant', () async {
    final h = Harness();
    addTearDown(h.close);
    await h.ready();
    await h.controller.change(
      'A',
      const EventSharingChoice(enabled: true, selectedTypes: 32),
    );
    h.joinedAt = '2026-09-14T00:00:00.0000001+00:00';
    await h.controller.refresh();
    expect(h.controller.choice('A').enabled, isFalse);
  });
}

final class Harness {
  Harness({
    Future<void> Function(BridgeEnvelope, BridgeConnection)? onFriendRequest,
  }) {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities([
      'eventSharing.settings',
      if (onFriendRequest != null) 'friendSharing.settings',
    ]);
    subscription = connection.incoming.listen((request) {
      if (onFriendRequest != null &&
          request.name.startsWith('friendSharing.')) {
        unawaited(onFriendRequest(request, connection));
      } else {
        unawaited(reply(request));
      }
    });
    controller = EventSharingController(session);
  }
  static const joined = '2026-09-01T00:00:00.1234567+00:00';
  String joinedAt = joined;
  final codes = ['A', 'B'];
  String subject = 'synthetic-owner';
  String publicationState = 'inactive';
  String widening = 'available';
  bool failSave = false;
  String? targetsFailure;
  String failCode = 'events.write_unconfirmed';
  int revisionStep = 1;
  Future<void> Function()? beforeSave;
  void Function()? afterSave;
  Future<void> Function()? beforeTargetsReply;

  /// The server refuses to read or save activity.
  String? eventsFailure;
  final requests = <String>[];
  void Function(String name)? onRequest;
  late final BridgeConnection connection;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> subscription;
  late final EventSharingController controller;
  final writes = <BridgeEnvelope>[];
  Map<String, Object?> snapshot = {
    'schemaVersion': 1,
    'revision': 0,
    'operationId': null,
    'appliedAt': null,
    'publicationEnabled': false,
    'settings': null,
  };
  Future<void> reply(BridgeEnvelope request) async {
    requests.add(request.name);
    onRequest?.call(request.name);
    if (request.name == 'eventSharing.save') {
      writes.add(request);
      await beforeSave?.call();
      if (!failSave && eventsFailure == null) {
        snapshot = {
          'schemaVersion': 1,
          'revision':
              (request.payload['expectedRevision'] as int) + revisionStep,
          'operationId': request.payload['operationId'],
          'appliedAt': DateTime.now().toUtc().toIso8601String(),
          'publicationEnabled': request.payload['publicationEnabled'],
          'settings': request.payload['settings'],
        };
        afterSave?.call();
      }
    }
    final failure = switch (request.name) {
      'eventSharing.read' || 'eventSharing.save' when eventsFailure != null =>
        eventsFailure,
      'eventSharing.save' when failSave => failCode,
      'privacy.communityTargets' => targetsFailure,
      _ => null,
    };
    final failed = failure != null;
    final response = BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: request.sessionGeneration,
      accountContext: BridgeAccountContext(
        environment: 'test',
        authority: 'scm',
        subject: subject,
      ),
      status: failed ? 'error' : 'ok',
      error: failed
          ? BridgeErrorBody(
              code: failure,
              message: 'fixture',
              retryable: false,
            )
          : null,
      payload: request.name == 'account.getCurrent'
          ? {'schemaVersion': 1, 'state': 'signedIn'}
          : request.name == 'privacy.communityTargets'
          ? {
              'schemaVersion': 2,
              'primaryFleetCode': null,
              'communities': [
                for (final code in codes)
                  {'code': code, 'name': code, 'joinedAt': joinedAt},
              ],
            }
          : {
              'snapshot': snapshot,
              'state': publicationState,
              'widening': widening,
            },
    );
    if (request.name == 'privacy.communityTargets') {
      await beforeTargetsReply?.call();
    }
    await connection.send(response);
  }

  Future<void> ready() async {
    for (var i = 0; i < 100 && !controller.canEdit; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(controller.canEdit, isTrue, reason: controller.error);
  }

  Future<void> close() async {
    controller.dispose();
    await subscription.cancel();
    await session.close();
    await connection.close();
  }
}
