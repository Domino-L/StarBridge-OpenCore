// D413: group and room messages are read only after a Core chat hint: the two
// joined lists, then the newest message of at most 12 spaces (not the one being
// viewed), at most one pass per interval. The Host decides what sounds.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/space_message_reader.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'space-message-fixture',
);

Map<String, Object?> _space(String kind, String key) => {
  'kind': kind,
  'spaceKey': key,
  'isOwner': false,
  'name': key,
  'description': '',
  'joinMode': 'OPEN',
  'capacity': 8,
};

final class _Host {
  _Host({this.parties = 2, this.groups = 14}) {
    final pair = InMemoryBridgeConnection.createPair();
    host = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities([BridgeSocialSpaces.capability]);
    _requests = host.incoming.listen((request) {
      if (request.name == 'socialSpaces.read') requests.add(request);
      final hold = this.hold;
      if (hold != null && request.name == 'socialSpaces.read') {
        unawaited(hold.future.then((_) => _answer(request)));
      } else {
        _answer(request);
      }
    });
  }

  final int parties, groups;
  late final BridgeConnection host;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> _requests;
  final requests = <BridgeEnvelope>[];
  Completer<void>? hold;
  bool signedIn = true;
  int _sequence = 1;

  List<String> get operations => [
    for (final request in requests)
      '${request.payload['operation']}:${request.payload['kind']}'
          '${request.payload['spaceKey'] == null ? '' : ':${request.payload['spaceKey']}'}',
  ];

  void hint() => unawaited(
    host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'socialSpaces.changed',
        sessionGeneration: 4,
        sequence: _sequence++,
        payload: const {'schemaVersion': 1},
      ),
    ),
  );

  void _answer(BridgeEnvelope request) {
    if (request.name == 'account.getCurrent') {
      _reply(request, {
        'schemaVersion': 1,
        'state': signedIn ? 'signedIn' : 'signedOut',
      });
      return;
    }
    final kind = request.payload['kind'] as String;
    final Object data = switch (request.payload['operation']) {
      'list' => {
        'items': [
          for (var i = 0; i < (kind == 'PARTY' ? parties : groups); i++)
            _space(kind, '${kind == 'PARTY' ? 'p' : 'g'}$i'),
        ],
        'nextAfter': null,
      },
      'history' => {
        'generation': request.sessionGeneration,
        'messages': const [],
        'latestSequence': 0,
        'lastReadSequence': 0,
      },
      final other => throw StateError('Unexpected read: $other'),
    };
    _reply(request, {'schemaVersion': 1, 'data': data});
  }

  void _reply(BridgeEnvelope request, Map<String, Object?> payload) {
    unawaited(
      host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          accountContext: _owner,
          status: 'ok',
          payload: payload,
        ),
      ),
    );
  }

  Future<void> close() async {
    await _requests.cancel();
    await session.close();
    await host.close();
  }
}

Future<void> _settle(SpaceMessageReader reader) async {
  for (var i = 0; i < 50; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final reading = reader.reading;
    if (reading != null) await reading;
  }
}

void main() {
  test('nothing is read without a hint; a hint reads both lists, then the '
      'newest message of at most 12 spaces, rooms first, passively', () async {
    final fixture = _Host();
    addTearDown(fixture.close);
    final reader = SpaceMessageReader(
      fixture.session,
      BridgeSocialSpaces(fixture.session),
      viewing: () => null,
    );
    addTearDown(reader.close);
    await _settle(reader);
    expect(fixture.requests, isEmpty);

    fixture.hint();
    await _settle(reader);
    expect(fixture.operations.take(2), ['list:PARTY', 'list:GROUP']);
    final checks = fixture.requests.skip(2).toList();
    expect(checks, hasLength(SpaceMessageReader.maxSpaces));
    expect(fixture.operations.skip(2).take(3), [
      'history:PARTY:p0',
      'history:PARTY:p1',
      'history:GROUP:g0',
    ]);
    for (final check in checks) {
      expect(check.payload['limit'], 1);
      expect(check.payload['passive'], isTrue);
      expect(check.payload.containsKey('after'), isFalse);
    }
  });

  test('the space being viewed is skipped', () async {
    final fixture = _Host(parties: 1, groups: 2);
    addTearDown(fixture.close);
    final reader = SpaceMessageReader(
      fixture.session,
      BridgeSocialSpaces(fixture.session),
      viewing: () => (kind: SocialSpaceKind.group, key: 'g0'),
    );
    addTearDown(reader.close);
    reader.hint();
    await _settle(reader);
    expect(fixture.operations, [
      'list:PARTY',
      'list:GROUP',
      'history:PARTY:p0',
      'history:GROUP:g1',
    ]);
  });

  test('hints during a pass or the wait collapse into one more pass after '
      'the interval', () async {
    final fixture = _Host(parties: 1, groups: 0);
    addTearDown(fixture.close);
    var now = DateTime.utc(2026, 11, 28, 12);
    final reader = SpaceMessageReader(
      fixture.session,
      BridgeSocialSpaces(fixture.session),
      viewing: () => null,
      now: () => now,
      wait: const Duration(milliseconds: 300),
    );
    addTearDown(reader.close);
    fixture.hold = Completer<void>();
    reader.hint();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    for (var i = 0; i < 5; i++) {
      reader.hint();
    }
    fixture.hold!.complete();
    fixture.hold = null;
    await _settle(reader);
    expect(
      fixture.operations.where((o) => o == 'list:PARTY'),
      hasLength(1),
      reason: 'The second pass waits for the interval',
    );
    now = now.add(const Duration(milliseconds: 300));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await _settle(reader);
    expect(
      fixture.operations.where((o) => o == 'list:PARTY'),
      hasLength(2),
      reason: 'All the hints became exactly one more pass',
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(fixture.operations.where((o) => o == 'list:PARTY'), hasLength(2));
  });

  testWidgets('it reads with the window in the background or minimised, '
      'away from the home page', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await tester.runAsync(() async {
      final fixture = _Host(parties: 1, groups: 0);
      final reader = SpaceMessageReader(
        fixture.session,
        BridgeSocialSpaces(fixture.session),
        viewing: () => null,
      );
      reader.hint();
      await _settle(reader);
      expect(fixture.operations, [
        'list:PARTY',
        'list:GROUP',
        'history:PARTY:p0',
      ]);
      await reader.close();
      await fixture.close();
    });
  });

  test('signed out, or closed: no message reads', () async {
    final fixture = _Host()..signedIn = false;
    addTearDown(fixture.close);
    final reader = SpaceMessageReader(
      fixture.session,
      BridgeSocialSpaces(fixture.session),
      viewing: () => null,
    );
    reader.hint();
    await _settle(reader);
    expect(fixture.requests, isEmpty, reason: 'No Core read when signed out');
    await reader.close();
    fixture
      ..signedIn = true
      ..hint();
    await _settle(reader);
    expect(fixture.requests, isEmpty, reason: 'A closed reader ignores hints');
  });
}
