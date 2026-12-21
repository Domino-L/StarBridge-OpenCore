import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';

import '../../features/settings/event_sharing_workspace_fixture.dart';
import '../../features/settings/local_privacy_page_test.dart'
    show scopeCheckbox;

import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3do_test.dart' as fixture;

const _timeout = Timeout(Duration(seconds: 45));

const _joined = '2026-09-01T00:00:00.1234567+00:00';
const _rejoined = '2026-10-16T00:00:00.1234567+00:00';

Map<String, Object?> _absent() => {
  'schemaVersion': 1,
  'revision': 0,
  'operationId': null,
  'appliedAt': null,
  'publicationEnabled': false,
  'settings': null,
};

Map<String, Object?> _saved({int revision = 1, bool off = false}) => {
  'schemaVersion': 1,
  'revision': revision,
  'operationId': '0' * 32,
  'appliedAt': '2026-10-16T00:00:00Z',
  'publicationEnabled': !off,
  'settings': {
    'room': {'enabled': !off, 'selectedTypes': 47},
    'communities': [
      {
        'code': 'A',
        'joinedAt': _joined,
        'choice': {'enabled': !off, 'selectedTypes': 32},
      },
      {
        'code': 'B',
        'joinedAt': _joined,
        'choice': {'enabled': false, 'selectedTypes': 8},
      },
    ],
  },
};

Future<void> _frames(WidgetTester t, {int count = 10}) async {
  for (var i = 0; i < count; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _microtasks() async {
  for (var i = 0; i < 60; i++) {
    await Future<void>.value();
  }
}

/// Owns only the synthetic transport, never an extra EventSharingController.
/// Every test reaches the single controller created by the production page.
class _Host {
  _Host() {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 4)
      ..acceptHostCapabilities(const ['eventSharing.settings']);
    subscription = connection.incoming.listen((request) {
      if (request.messageType == 'request') unawaited(_reply(request));
    });
  }
  late final BridgeConnection connection;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> subscription;
  Map<String, Object?> snapshot = _absent();
  final reads = <BridgeEnvelope>[];
  final directories = <BridgeEnvelope>[];
  final writes = <BridgeEnvelope>[];
  final codes = ['A', 'B'];
  String joinedAt = _joined;
  String subject = 'synthetic-event-owner';
  String state = 'inactive';
  bool reject = false;
  String failCode = 'events.write_unconfirmed';
  bool loseReceipt = false;
  bool rejectRead = false;
  bool closed = false;
  int sequence = 0;
  Completer<void>? readGate;
  Completer<void>? writeGate;

  BridgeAccountContext get account => BridgeAccountContext(
    environment: 'test',
    authority: 'scm',
    subject: subject,
  );

  Future<void> _reply(BridgeEnvelope request) async {
    final context = request.accountContext ?? account;
    final reading = request.name == 'eventSharing.read';
    final writing = request.name == 'eventSharing.save';
    final directory = request.name == 'privacy.communityTargets';
    final before = Map<String, Object?>.of(snapshot);
    if (reading) reads.add(request);
    if (directory) directories.add(request);
    if (writing) {
      writes.add(request);
      if (!reject) {
        snapshot = {
          'schemaVersion': 1,
          'revision': (request.payload['expectedRevision'] as int) + 1,
          'operationId': request.payload['operationId'],
          'appliedAt': '2026-10-16T00:00:00Z',
          'publicationEnabled': request.payload['publicationEnabled'],
          'settings': request.payload['settings'],
        };
      }
    }
    final savedReply = Map<String, Object?>.of(snapshot);
    final replyState = state;
    final pause = reading
        ? readGate
        : writing
        ? writeGate
        : null;
    final failed = writing && (reject || loseReceipt) || reading && rejectRead;
    if (pause != null) await pause.future;
    if (closed) return;
    final body = request.name == 'account.getCurrent'
        ? <String, Object?>{'schemaVersion': 1, 'state': 'signedIn'}
        : directory
        ? <String, Object?>{
            'schemaVersion': 2,
            'primaryFleetCode': null,
            'communities': [
              for (final code in codes)
                {
                  'code': code,
                  'name': 'Organization $code',
                  'joinedAt': joinedAt,
                },
            ],
          }
        : <String, Object?>{
            'snapshot': reading ? before : savedReply,
            'widening': 'available',
            'state': replyState,
          };
    await connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: context,
        status: failed ? 'error' : 'ok',
        error: failed
            ? BridgeErrorBody(
                code: reading ? 'events.read_unconfirmed' : failCode,
                message: 'synthetic response loss',
                retryable: false,
              )
            : null,
        payload: body,
      ),
    );
  }

  void finishRead() {
    final gate = readGate;
    readGate = null;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  void finishWrite() {
    final gate = writeGate;
    writeGate = null;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  Future<void> accountChanged() => connection.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: 'account.changed',
      sessionGeneration: 4,
      sequence: sequence++,
      accountContext: account,
      payload: const {'schemaVersion': 1},
    ),
  );
  Future<void> close() async {
    closed = true;
    finishRead();
    finishWrite();
    await subscription.cancel();
    await session.close();
    await connection.close();
  }
}

class _Mounted {
  _Mounted(this.host, this.suite);
  final _Host host;
  final InteractionSuite suite;

  late EventSharingController controller;
  bool unmounted = false;

  Widget app() {
    Widget page = EventSharingTestWorkspace(session: host.session);

    return fixture.scopedApp(page, suite);
  }

  Future<void> mount(WidgetTester t, {bool settle = true}) async {
    fixture.size(t, const Size(1200, 1000));
    await t.pumpWidget(app());
    // Retrieve the page's actual controller after only two first mount frames.
    // In race tests the Bridge read gate is still closed through these frames.
    await t.pump();
    await t.pump();
    controller =
        (t.state(find.byType(EventSharingTestWorkspace)) as dynamic).controller
            as EventSharingController;
    if (settle) await _frames(t);
  }

  Future<void> unmount(WidgetTester t) async {
    if (unmounted) return;
    unmounted = true;
    await t.pumpWidget(const SizedBox.shrink());
    await _frames(t, count: 2);
  }

  Future<void> close(WidgetTester t) async {
    await unmount(t);
    host.finishRead();
    host.finishWrite();
    await _frames(t, count: 2);
    await t.runAsync(host.close);
  }
}

EventScopeEditor _scope(WidgetTester t, String scope) =>
    t.widget<EventScopeEditor>(
      find.byWidgetPredicate(
        (w) => w is EventScopeEditor && w.scopeKey == scope,
      ),
    );

Future<void> _tap(WidgetTester t, String key) =>
    _tapVisible(t, find.byKey(Key(key)));

Future<void> _tapVisible(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pump();
  await t.tap(target);
  await t.pump();
}

Future<void> _adoptSuggestion(WidgetTester t) async {
  await _tap(t, 'event-sharing-adopt-suggestion');
  await _frames(t);
  await _tap(t, 'privacy-sharing-suggestion-confirm');
  await _frames(t);
}

void main() {
  setUpAll(fixture.loadFonts);
  for (final suite in InteractionSuite.values) {
    testWidgets(
      '$suite first-use read and refresh never write before confirmation',
      (t) async {
        final host = _Host()..readGate = Completer<void>();
        final page = _Mounted(host, suite);
        try {
          await page.mount(t, settle: false);
          await _microtasks();
          expect(host.reads, hasLength(1));
          expect(host.writes, isEmpty);
          host.finishRead();
          await _frames(t);
          expect(page.controller.snapshot!['revision'], 0);
          expect(_scope(t, 'event-room').choice.enabled, isFalse);
          host.readGate = Completer<void>();
          final refresh = page.controller.refresh();
          await _frames(t, count: 2);
          expect(page.controller.busy, isTrue);
          expect(_scope(t, 'event-room').canEdit, isFalse);
          expect(host.writes, isEmpty);
          host.finishRead();
          await refresh;
          await _frames(t);
          await _adoptSuggestion(t);
          expect(host.writes, hasLength(1));
          expect(host.writes.single.payload['expectedRevision'], 0);
          expect(host.writes.single.payload['basisRevision'], 0);
          final settings = host.writes.single.payload['settings'] as Map;
          expect(settings['room'], {'enabled': true, 'selectedTypes': 47});
          expect(
            (settings['communities'] as List).map(
              (r) => (r as Map)['joinedAt'],
            ),
            [_joined, _joined],
          );
        } finally {
          await page.close(t);
        }
      },
      timeout: _timeout,
    );

    testWidgets('$suite an absent event setting saves only the edited room', (
      t,
    ) async {
      final host = _Host();
      final page = _Mounted(host, suite);
      try {
        await page.mount(t);
        await _tap(t, 'privacy-scope-event-room-audience-events-enabled');
        await _frames(t);
        expect(host.writes, hasLength(1));
        expect(host.writes.single.payload['expectedRevision'], 0);
        expect(host.writes.single.payload['basisRevision'], 0);
        expect(host.writes.single.payload['settings'], {
          'room': {'enabled': true, 'selectedTypes': 47},
          'communities': <Object>[],
        });
        expect(_scope(t, 'event-A').choice.effectiveTypes, 0);
        expect(_scope(t, 'event-B').choice.effectiveTypes, 0);
      } finally {
        await page.close(t);
      }
    }, timeout: _timeout);

    testWidgets(
      '$suite audience off retains its type mask and independent scopes',
      (t) async {
        final host = _Host()..snapshot = _saved();
        final page = _Mounted(host, suite);
        try {
          await page.mount(t);
          await _tap(t, 'privacy-scope-event-A-audience-events-enabled');
          await _frames(t);
          expect(host.writes, hasLength(1));
          final request = host.writes.single.payload;
          expect(request['expectedRevision'], 1);
          expect(request['basisRevision'], 1);
          expect(request['publicationEnabled'], isTrue);
          expect(request['operationId'], matches(RegExp(r'^[0-9a-f]{32}$')));
          expect(request['settings'], {
            'room': {'enabled': true, 'selectedTypes': 47},
            'communities': [
              {
                'code': 'A',
                'joinedAt': _joined,
                'choice': {'enabled': false, 'selectedTypes': 32},
              },
              {
                'code': 'B',
                'joinedAt': _joined,
                'choice': {'enabled': false, 'selectedTypes': 8},
              },
            ],
          });
          expect(page.controller.snapshot!['revision'], 2);
          expect(_scope(t, 'event-A').choice.selectedTypes, 32);
        } finally {
          await page.close(t);
        }
      },
      timeout: _timeout,
    );

    testWidgets(
      '$suite rapid room changes write independently and serialize revisions',
      (t) async {
        final host = _Host()
          ..snapshot = _saved()
          ..writeGate = Completer<void>();
        final page = _Mounted(host, suite);
        try {
          await page.mount(t);
          final room = _scope(t, 'event-room');
          room.onChanged(
            (c) => c.copyWith(selectedTypes: c.selectedTypes & ~4),
          );
          room.onChanged((c) => c.copyWith(enabled: false));
          await _frames(t, count: 2);
          expect(host.writes, hasLength(1));
          expect(page.controller.changes.busy, isTrue);
          expect(_scope(t, 'event-room').choice.enabled, isFalse);
          host.finishWrite();
          await _frames(t);
          expect(host.writes, hasLength(2));
          expect(host.writes.map((w) => w.payload['expectedRevision']), [1, 2]);
          expect((host.writes.last.payload['settings'] as Map)['room'], {
            'enabled': false,
            'selectedTypes': 43,
          });
        } finally {
          await page.close(t);
        }
      },
      timeout: _timeout,
    );

    testWidgets('$suite rejected write reverts and never replays on refresh', (
      t,
    ) async {
      final host = _Host()
        ..snapshot = _saved()
        ..reject = true;
      final page = _Mounted(host, suite);
      try {
        await page.mount(t);
        await _tapVisible(t, scopeCheckbox('event-room', 'ship'));
        await _frames(t);
        expect(host.writes, hasLength(1));
        expect(_scope(t, 'event-room').choice.selectedTypes, 47);
        expect(
          page.controller.changes.errorKey,
          'settings.privacy.events.unavailable',
        );
        host.reject = false;
        await page.controller.refresh();
        await _frames(t);
        expect(host.writes, hasLength(1));
        await _tapVisible(t, scopeCheckbox('event-room', 'ship'));
        await _frames(t);
        expect(host.writes, hasLength(2));
        expect(_scope(t, 'event-room').choice.selectedTypes, 43);
      } finally {
        await page.close(t);
      }
    }, timeout: _timeout);

    testWidgets(
      '$suite lost receipt reads authoritative settings without replay',
      (t) async {
        final host = _Host()
          ..snapshot = _saved()
          ..loseReceipt = true;
        final page = _Mounted(host, suite);
        try {
          await page.mount(t);
          await _tapVisible(t, scopeCheckbox('event-room', 'ship'));
          await _frames(t);
          expect(host.writes, hasLength(1));
          expect(_scope(t, 'event-room').choice.selectedTypes, 47);
          host.loseReceipt = false;
          await page.controller.refresh();
          await _frames(t);
          expect(_scope(t, 'event-room').choice.selectedTypes, 43);
          expect(
            page.controller.snapshot!['operationId'],
            host.writes.single.payload['operationId'],
          );
          expect(host.writes, hasLength(1));
        } finally {
          await page.close(t);
        }
      },
      timeout: _timeout,
    );

    testWidgets(
      '$suite host conflict reloads its revision and settlement values',
      (t) async {
        final host = _Host();
        final page = _Mounted(host, suite);
        try {
          await page.mount(t);
          host.snapshot = _saved(revision: 8, off: true);
          host.reject = true;
          host.failCode = 'events.conflict';
          await _tap(t, 'privacy-scope-event-room-audience-events-enabled');
          await _frames(t);
          expect(host.writes, hasLength(1));
          expect(page.controller.snapshot!['revision'], 8);
          expect(_scope(t, 'event-room').choice.enabled, isFalse);
          expect(
            page.controller.changes.errorKey,
            'settings.privacy.events.settlementConflict',
          );
          expect(host.reads.length, greaterThan(1));
        } finally {
          await page.close(t);
        }
      },
      timeout: _timeout,
    );

    testWidgets(
      '$suite account retirement drops a queued second write and late receipt',
      (t) async {
        final host = _Host()
          ..snapshot = _saved()
          ..writeGate = Completer<void>();
        final page = _Mounted(host, suite);
        try {
          await page.mount(t);
          _scope(t, 'event-room').onChanged((c) => c.copyWith(enabled: false));
          _scope(t, 'event-A').onChanged((c) => c.copyWith(enabled: false));
          await _frames(t, count: 2);
          expect(host.writes, hasLength(1));
          host.subject = 'synthetic-replacement-owner';
          await host.accountChanged();
          await _frames(t, count: 2);
          host.finishWrite();
          await _frames(t);
          expect(host.writes, hasLength(1));
          expect(page.controller.changes.busy, isFalse);
          expect(page.controller.changes.errorKey, isNull);
          expect(t.takeException(), isNull);
        } finally {
          await page.close(t);
        }
      },
      timeout: _timeout,
    );

    testWidgets('$suite page removal keeps an accepted receipt alive', (
      t,
    ) async {
      final host = _Host()
        ..snapshot = _saved()
        ..writeGate = Completer<void>();
      final page = _Mounted(host, suite);
      try {
        await page.mount(t);
        _scope(t, 'event-room').onChanged((c) => c.copyWith(enabled: false));
        await _frames(t, count: 2);
        expect(host.writes, hasLength(1));
        await page.unmount(t);
        host.finishWrite();
        await _frames(t);
        expect(host.writes, hasLength(1));
        expect((host.snapshot['settings'] as Map)['room'], {
          'enabled': false,
          'selectedTypes': 47,
        });
        expect(t.takeException(), isNull);
      } finally {
        await page.close(t);
      }
    }, timeout: _timeout);

    testWidgets(
      '$suite saved OFF is distinct from absent and never adopts defaults',
      (t) async {
        final host = _Host()..snapshot = _saved(off: true);
        final page = _Mounted(host, suite);
        try {
          await page.mount(t);
          expect(
            find.byKey(const Key('event-sharing-adopt-suggestion')),
            findsNothing,
          );
          expect(host.writes, isEmpty);
          expect(_scope(t, 'event-room').choice.enabled, isFalse);
          expect(_scope(t, 'event-A').choice.enabled, isFalse);
          expect(page.controller.snapshot!['revision'], 1);
        } finally {
          await page.close(t);
        }
      },
      timeout: _timeout,
    );

    testWidgets('$suite consent authorizes only memberships actually shown', (
      t,
    ) async {
      final host = _Host();
      final page = _Mounted(host, suite);
      try {
        await page.mount(t);
        await _tap(t, 'event-sharing-adopt-suggestion');
        await _frames(t);
        expect(host.writes, isEmpty);
        host.codes.add('C');
        await page.controller.refresh();
        await _frames(t);
        await _tap(t, 'privacy-sharing-suggestion-confirm');
        await _frames(t);
        expect(host.writes, hasLength(1));
        final rows =
            (host.writes.single.payload['settings'] as Map)['communities']
                as List;
        expect(rows.map((r) => (r as Map)['code']), ['A', 'B']);
        expect(rows.every((r) => (r as Map)['joinedAt'] == _joined), isTrue);
        expect(_scope(t, 'event-C').choice.effectiveTypes, 0);
      } finally {
        await page.close(t);
      }
    }, timeout: _timeout);

    for (final barrier in ['owner', 'revision', 'rejoin', 'departure']) {
      testWidgets('$suite an open consent cannot cross $barrier changes', (
        t,
      ) async {
        final host = _Host();
        final page = _Mounted(host, suite);
        try {
          await page.mount(t);
          await _tap(t, 'event-sharing-adopt-suggestion');
          await _frames(t);
          switch (barrier) {
            case 'owner':
              host.subject = 'synthetic-replacement-owner';
              await host.accountChanged();
            case 'revision':
              host.snapshot = _saved(off: true);
              await page.controller.refresh();
            case 'rejoin':
              host.joinedAt = _rejoined;
              await page.controller.refresh();
            case 'departure':
              host.codes.remove('B');
              await page.controller.refresh();
          }
          await _frames(t);
          await _tap(t, 'privacy-sharing-suggestion-confirm');
          await _frames(t);
          expect(host.writes, isEmpty);
          expect(page.controller.changes.busy, isFalse);
        } finally {
          await page.close(t);
        }
      }, timeout: _timeout);
    }
  }
}
