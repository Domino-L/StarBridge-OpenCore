// D381: with SCM Core groups and rooms, the home shelf's background room read
// reads Core invitations and owned-room join requests so the Host can sound and
// show the room reminder. Nothing reads a Relay room route.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_room_features.dart';
import 'package:starbridge_flutter/app/composition/core_space_reminders.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'reminder-fixture',
);
const _reminder = {
  'schemaVersion': 1,
  'revision': 2,
  'invitations': 1,
  'applications': 0,
  'desktopEligible': false,
};

Map<String, Object?> _room(String key, bool isOwner) => {
  'kind': 'PARTY',
  'spaceKey': key,
  'isOwner': isOwner,
  'name': key,
  'description': '',
  'joinMode': 'INVITE_ONLY',
  'capacity': 8,
  'expiresAt': '2026-11-29T12:00:00Z',
  'createdAt': '2026-11-28T12:00:00Z',
};

final class _Host {
  _Host() {
    final pair = InMemoryBridgeConnection.createPair();
    host = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities([BridgeSocialSpaces.capability]);
    _requests = host.incoming.listen((request) {
      requests.add(request);
      if (hold != null && request.name == 'socialSpaces.read') {
        held.add(request);
        return;
      }
      _answer(request);
    });
  }

  late final BridgeConnection host;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> _requests;
  final requests = <BridgeEnvelope>[];
  final held = <BridgeEnvelope>[];
  Completer<void>? hold;
  bool failInvitations = false;
  bool signedIn = true;

  List<String> get operations => [
    for (final request in requests)
      if (request.name == 'socialSpaces.read')
        '${request.payload['operation']}'
            '${request.payload['spaceKey'] == null ? '' : ':${request.payload['spaceKey']}'}',
  ];

  void release() {
    hold = null;
    for (final request in held) {
      _answer(request);
    }
    held.clear();
  }

  void _answer(BridgeEnvelope request) {
    if (request.name == 'account.getCurrent') {
      _reply(request, {
        'schemaVersion': 1,
        'state': signedIn ? 'signedIn' : 'signedOut',
      });
      return;
    }
    final operation = request.payload['operation'];
    if (operation == 'invitations' && failInvitations) {
      _reply(request, null, error: 'socialSpaces.unavailable');
      return;
    }
    final Object data = switch (operation) {
      'invitations' => {'items': const [], 'nextAfter': null},
      'list' => {
        'items': [
          _room('owned-a', true),
          _room('joined', false),
          _room('owned-b', true),
          _room('owned-c', true),
        ],
        'nextAfter': null,
      },
      'applications' => {'items': const [], 'nextAfter': null},
      _ => throw StateError('Unexpected reminder read: $operation'),
    };
    _reply(request, {
      'schemaVersion': 1,
      'data': data,
      if (operation == 'invitations') 'localReminder': _reminder,
    });
  }

  void _reply(BridgeEnvelope request, Object? payload, {String? error}) {
    unawaited(
      host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          accountContext: _owner,
          status: error == null ? 'ok' : 'error',
          error: error == null
              ? null
              : BridgeErrorBody(
                  code: error,
                  message: 'Fixture error',
                  retryable: false,
                ),
          payload: (payload as Map<String, Object?>?) ?? {'schemaVersion': 1},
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

void main() {
  test('each read backs off on its own; a signed-out account is not a '
      'failure; success reads on time again', () async {
    final fixture = _Host();
    addTearDown(fixture.close);
    var now = DateTime.utc(2026, 11, 28, 12);
    final port = CoreSpaceReminderRoomsPort(fixture.session, now: () => now);
    addTearDown(port.close);
    int reads(String operation) =>
        fixture.operations.where((o) => o == operation).length;
    Future<void> after(int seconds) async {
      now = now.add(Duration(seconds: seconds));
      await port.read();
    }

    fixture.failInvitations = true;
    await port.read();
    expect((reads('invitations'), reads('list')), (1, 1));
    await after(30);
    expect(
      (reads('invitations'), reads('list')),
      (1, 2),
      reason: 'a failed invitation read waits a minute; the room list does not',
    );
    await after(31);
    expect(reads('invitations'), 2);
    await after(60);
    expect(reads('invitations'), 2, reason: 'the second failure waits two');
    await after(61);
    expect(reads('invitations'), 3);
    for (var i = 0; i < 4; i++) {
      await after(CoreSpaceReminderRoomsPort.maxBackoff.inSeconds);
    }
    expect(reads('invitations'), 7, reason: 'never more than five minutes');

    fixture.failInvitations = false;
    await after(CoreSpaceReminderRoomsPort.maxBackoff.inSeconds);
    await after(30);
    expect(reads('invitations'), 9, reason: 'success reads on time again');

    fixture.signedIn = false;
    fixture.requests.clear();
    await after(30);
    await after(30);
    expect(
      fixture.requests.where((r) => r.name == 'account.getCurrent'),
      hasLength(4),
      reason: 'signed out reads nothing from Core and does not back off',
    );
    expect(fixture.operations, isEmpty);
  });

  test(
    'passes are at least 30 seconds apart and only in the foreground',
    () async {
      final fixture = _Host();
      addTearDown(fixture.close);
      var now = DateTime.utc(2026, 11, 28, 12);
      var foreground = true;
      final port = CoreSpaceReminderRoomsPort(
        fixture.session,
        now: () => now,
        foreground: () => foreground,
      );
      addTearDown(port.close);
      int passes() =>
          fixture.operations.where((o) => o == 'invitations').length;

      await port.read();
      now = now.add(const Duration(seconds: 10));
      await port.read();
      expect(passes(), 1);
      now = now.add(const Duration(seconds: 20));
      await port.read();
      expect(passes(), 2);
      foreground = false;
      now = now.add(const Duration(minutes: 2));
      await port.read();
      expect(
        passes(),
        2,
        reason: 'a minimised or background window reads nothing',
      );
    },
  );

  testWidgets('the room session never polls a home-shelf-only port', (
    tester,
  ) async {
    final fixture = _Host();
    addTearDown(fixture.close);
    var elapsed = Duration.zero;
    final start = DateTime.utc(2026, 11, 28, 12);
    final port = CoreSpaceReminderRoomsPort(
      fixture.session,
      now: () => start.add(elapsed),
    );
    final rooms = PartyRoomsModule(port, now: () => start.add(elapsed));
    addTearDown(rooms.dispose);
    rooms.startSession();
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      elapsed += const Duration(seconds: 8);
      await tester.pump(const Duration(seconds: 8));
      await tester.pump();
    }
    expect(
      fixture.operations.where((o) => o == 'invitations'),
      hasLength(1),
      reason: 'only the start read; the 8-second room timer skips this port',
    );
  });

  test('a background room read reads Core invitations and owned-room join '
      'requests, and hands the Host reminder on', () async {
    final fixture = _Host();
    addTearDown(fixture.close);
    final reminders = <Object?>[];
    final port = createAppRoomsPort(fixture.session, onReminder: reminders.add);
    addTearDown(port.close);

    final result = await port.read();

    expect(port, isA<CoreSpaceReminderRoomsPort>());
    expect(result.state, RoomReadState.unavailable);
    expect(result.failure, CoreSpaceReminderRoomsPort.failure);
    expect(fixture.operations, [
      'invitations',
      'list',
      'applications:owned-a',
      'applications:owned-b',
    ], reason: 'join requests only for owned rooms, at most two per pass');
    expect(
      fixture.requests.where((request) => request.name.startsWith('party')),
      isEmpty,
    );
    final invitations = fixture.requests.firstWhere(
      (request) => request.name == 'socialSpaces.read',
    );
    expect(invitations.payload['operation'], 'invitations');
    expect(invitations.payload.containsKey('after'), isFalse);
    expect(reminders.whereType<Map>().single['invitations'], 1);
  });

  test('overlapping reads share one pass; a failed invitation read still '
      'reads join requests; a closed port reads nothing', () async {
    final fixture = _Host();
    addTearDown(fixture.close);
    var now = DateTime.utc(2026, 11, 28, 12);
    final port = CoreSpaceReminderRoomsPort(fixture.session, now: () => now);

    fixture.hold = Completer<void>();
    final first = port.read();
    final second = port.read();
    await pumpEventQueue();
    fixture.release();
    await Future.wait([first, second]);
    expect(
      fixture.operations.where((operation) => operation == 'invitations'),
      hasLength(1),
    );

    fixture.requests.clear();
    fixture.failInvitations = true;
    now = now.add(CoreSpaceReminderRoomsPort.minInterval);
    await port.read();
    expect(fixture.operations, [
      'invitations',
      'list',
      'applications:owned-a',
      'applications:owned-b',
    ]);

    fixture.failInvitations = false;
    fixture.requests.clear();
    await port.close();
    now = now.add(const Duration(minutes: 10));
    final closed = await port.read();
    expect(closed.state, RoomReadState.unavailable);
    expect(fixture.requests, isEmpty);
  });
}
