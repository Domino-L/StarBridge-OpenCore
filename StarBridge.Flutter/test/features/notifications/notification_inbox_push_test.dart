import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

class _Fixture {
  _Fixture() {
    session.acceptHostCapabilities([
      'notificationInbox.read',
      'notificationInbox.markRead',
    ]);
    host = pair.host.incoming.listen((request) {
      if (request.name == 'notificationInbox.markRead') {
        marks.add((request.payload['references'] as List).cast<String>());
        if (!failMark && !partialMark) read = true;
      }
      if (request.name == 'notificationInbox.read') {
        reads++;
        requests.add(request.payload);
        if (hold) {
          pending = request;
          return;
        }
      }
      unawaited(answer(request));
    });
  }
  static const owner = BridgeAccountContext(
    environment: 'fixture',
    authority: 'starbridge-relay-test',
    subject: 'fixture',
  );
  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 1,
  );
  late final controller = NotificationInboxController(session);
  late final StreamSubscription<BridgeEnvelope> host;
  int reads = 0, sequence = 0;
  bool hold = false, read = false;
  bool failMark = false, paginated = false, malformedRow = false;
  bool partialSource = false, partialMark = false, secondRow = false;
  String reference = 'a' * 32;
  final marks = <List<String>>[];
  bool? healthy = true;
  bool hallReady = false;
  final requests = <Map<String, Object?>>[];
  BridgeEnvelope? pending;
  Future<void> answer(BridgeEnvelope request) => pair.host.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: 1,
      accountContext: owner,
      status: 'ok',
      payload: request.name == 'account.getCurrent'
          ? {'schemaVersion': 1, 'state': 'legacySignedIn'}
          : request.name == 'notificationInbox.markRead'
          ? {
              'schemaVersion': 1,
              'confirmed': !failMark && !partialMark,
              if (partialMark && request.payload['includeResults'] == true)
                'results': [
                  for (final ref in (request.payload['references'] as List))
                    {'reference': ref, 'confirmed': ref == reference},
                ],
            }
          : {
              'schemaVersion': 1,
              if (request.payload['includeSources'] == true &&
                  (paginated || partialSource))
                'sources': {
                  'scm': {
                    'ok': !partialSource,
                    'count': partialSource ? 0 : 1,
                    'hasMore': paginated && request.payload['scmPage'] != 2,
                    'snapshot': 'e' * 32,
                    'page': request.payload['scmPage'] ?? 1,
                  },
                },
              if (healthy != null) 'scmPushHealthy': healthy,
              'hallInboxReady': hallReady,
              'unreadCount': read ? 0 : (secondRow ? 2 : 1),
              'items': [
                {
                  'reference': reference,
                  'eventKey': 'b' * 64,
                  // D579: trade progress is a record (no bell); count a kind
                  // the inbox owns.
                  'category': 'fleet',
                  'priority': 'normal',
                  'title': 'Shipped',
                  'body': 'Fixture',
                  'createdAt': '2026-10-29T00:00:00Z',
                  'read': read,
                  'isAvailable': true,
                  'actionTarget': 'marketplace_trade',
                  'actionLabel': '',
                },
                if (secondRow)
                  {
                    'reference': 'd' * 32,
                    'eventKey': 'f' * 64,
                    'category': 'system',
                    'priority': 'normal',
                    'title': 'Second',
                    'body': '',
                    'createdAt': '2026-10-29T00:00:00Z',
                    'read': read,
                    'isAvailable': true,
                    'actionTarget': '',
                    'actionLabel': '',
                  },
                if (malformedRow) {'reference': 'invalid', 'read': false},
              ],
            },
    ),
  );
  Future<void> push({
    bool healthy = true,
    Map<String, Object?>? payload,
    int generation = 1,
  }) => pair.host.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: 'notificationInbox.changed',
      sessionGeneration: generation,
      sequence: ++sequence,
      payload: payload ?? {'schemaVersion': 1, 'scmPushHealthy': healthy},
    ),
  );
  Future<void> hall(int connection) => pair.host.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: 'marketplace.realtime',
      sessionGeneration: 1,
      sequence: ++sequence,
      payload: {
        'schemaVersion': 1,
        'push': {'kind': 'inboxHealth', 'connection': connection},
      },
    ),
  );

  bool _controllerDisposed = false;
  // Synchronous: cancels the periodic timer before the pending-timer check.
  void disposeController() {
    if (_controllerDisposed) return;
    _controllerDisposed = true;
    controller.dispose();
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    disposeController();
    await host.cancel();
    await session.close();
    await pair.host.close();
  }
}

void main() {
  testWidgets(
    'earned never populates the inbox; inbox push reads its own items',
    (tester) async {
      final f = _Fixture();
      addTearDown(f.close);
      final c = f.controller;
      expect(await c.refresh(), isTrue);
      final reads = f.reads;
      f.secondRow = true;
      await f.pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'event',
          name: 'achievements.earned',
          sessionGeneration: 1,
          sequence: ++f.sequence,
          payload: const {'schemaVersion': 1, 'achievementId': 'first-entry'},
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(f.reads, reads);
      expect(c.items, hasLength(1));
      await f.push();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(f.reads, reads + 1);
      expect(c.items, hasLength(2));
      f.disposeController();
    },
  );

  testWidgets(
    'BUILD128 queues a busy click, remaps its reference and retries a failed write',
    (tester) async {
      final f = _Fixture()..failMark = true;
      addTearDown(f.close);
      final c = f.controller;
      expect(await c.refresh(), isTrue);
      final selected = c.items.single;
      f.hold = true;
      final reload = c.refresh();
      await tester.pump();
      final mark = c.markRead([selected]);
      expect(c.items.single.read, isTrue);
      expect(f.marks, isEmpty);
      f.hold = false;
      f.reference = 'c' * 32;
      await f.answer(f.pending!);
      expect(await reload, isTrue);
      expect(await mark, isFalse);
      expect(f.marks, [
        ['c' * 32],
      ]);
      expect(c.items.single.read, isFalse);
      expect(c.error, 'write');

      f.failMark = false;
      expect(await c.markRead([c.items.single]), isTrue);
      await tester.pump();
      expect(f.marks, [
        ['c' * 32],
        ['c' * 32],
      ]);
      expect(c.items.single.read, isTrue);
    },
  );

  testWidgets('BUILD128 requests SCM page two and skips one malformed row', (
    tester,
  ) async {
    final f = _Fixture()..paginated = true;
    addTearDown(f.close);
    final c = f.controller;
    expect(await c.refresh(), isTrue);
    expect(c.scmHasMore, isTrue);
    f.malformedRow = true;
    expect(await c.loadMore(), isTrue);
    expect(f.requests.last['scmPage'], 2);
    expect(f.requests.last['scmSnapshot'], 'e' * 32);
    expect(f.requests.last.containsKey('allowScmCache'), isFalse);
    expect(c.items.single.title, 'Shipped');
    expect(c.skippedItems, 1);
    expect(c.scmHasMore, isFalse);
    f.malformedRow = false;
    await f.push();
    await tester.pump();
    expect(f.requests.last['scmPage'], 2);
    expect(f.requests.last['scmSnapshot'], 'e' * 32);
    expect(f.requests.last.containsKey('allowScmCache'), isFalse);
  });
  testWidgets('BUILD128 FIX3 normal first read negotiates partial sources', (
    tester,
  ) async {
    final f = _Fixture()..partialSource = true;
    addTearDown(f.close);
    expect(await f.controller.refresh(), isTrue);
    expect(f.requests.single, {'schemaVersion': 1, 'includeSources': true});
    expect(f.controller.scmPartial, isTrue);
    expect(f.controller.scmHasMore, isFalse);
  });

  testWidgets('BUILD128 FIX3 only failed read receipts are sent again', (
    tester,
  ) async {
    final f = _Fixture()
      ..secondRow = true
      ..partialMark = true;
    addTearDown(f.close);
    final c = f.controller;
    expect(await c.refresh(), isTrue);
    expect(await c.markRead(c.items), isFalse);
    expect(c.items.map((item) => item.read), [true, false]);
    expect(c.unread.value, 1);
    expect(await c.refresh(), isTrue); // Fixture still reports both unread.
    expect(c.items.map((item) => item.read), [true, false]);
    f.partialMark = false;
    expect(await c.markRead(c.items), isTrue);
    expect(f.marks, [
      ['a' * 32, 'd' * 32],
      ['d' * 32],
    ]);
  });

  testWidgets('late healthy response cannot undo a disconnect cache bypass', (
    tester,
  ) async {
    final f = _Fixture()..hallReady = true;
    addTearDown(f.close);
    expect(await f.controller.refresh(), isTrue);
    f.hold = true;
    await f.hall(1);
    await tester.pump();
    expect(f.requests.last, {
      'schemaVersion': 1,
      'includeSources': true,
    }); // BUILD128 FIX3
    f.hallReady = false;
    await f.hall(0);
    await tester.pump();
    f.hold = false;
    await f.answer(f.pending!);
    await tester.pump();
    expect(f.reads, 3);
    expect(f.requests.last, {
      'schemaVersion': 1,
      'includeSources': true,
    }); // BUILD128 FIX3
  });

  testWidgets('presence and hall push arrivals force authoritative readback', (
    tester,
  ) async {
    final f = _Fixture();
    addTearDown(f.close);
    expect(await f.controller.refresh(), isTrue);
    expect(f.requests.single, {
      'schemaVersion': 1,
      'includeSources': true,
    }); // BUILD128 FIX3
    await f.push();
    await tester.pump();
    expect(f.requests.last, {
      'schemaVersion': 1,
      'includeSources': true,
    }); // BUILD128 FIX3
    expect(await f.controller.refresh(), isTrue);
    expect(f.requests.last, {
      'schemaVersion': 1,
      'includeSources': true,
    }); // BUILD128 FIX3
    expect(await f.controller.refresh(quiet: true), isTrue);
    expect(f.requests.last, {
      'schemaVersion': 1,
      'includeSources': true,
    }); // BUILD128 FIX3
    f.healthy = false;
    await f.push(healthy: false);
    await tester.pump();
    expect(f.requests.last, {
      'schemaVersion': 1,
      'includeSources': true,
    }); // BUILD128 FIX3
    await f.push(healthy: false);
    await tester.pump();
    expect(f.requests.last, {
      'schemaVersion': 1,
      'includeSources': true,
    }); // BUILD128 FIX3
  });

  testWidgets('old Host without health never receives cache permission', (
    tester,
  ) async {
    final f = _Fixture()..healthy = null;
    addTearDown(f.close);
    try {
      f.controller.start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      expect(f.reads, 2);
      expect(await f.controller.refresh(), isTrue);
      // BUILD128 FIX3
      expect(
        f.requests,
        everyElement({'schemaVersion': 1, 'includeSources': true}),
      );
    } finally {
      f.disposeController();
    }
  });

  testWidgets('unhealthy new Host automatic poll bypasses cache', (
    tester,
  ) async {
    final f = _Fixture()..healthy = false;
    addTearDown(f.close);
    try {
      f.controller.start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      expect(f.reads, 2);
      // BUILD128 FIX3
      expect(
        f.requests,
        everyElement({'schemaVersion': 1, 'includeSources': true}),
      );
      f.hallReady = true;
      await f.hall(1);
      await tester.pump();
      expect(f.reads, 3);
      expect(f.requests.last, {
        'schemaVersion': 1,
        'includeSources': true,
      }); // BUILD128 FIX3
      await tester.pump(const Duration(seconds: 60));
      expect(f.reads, 3);
      f.hallReady = false;
      await f.hall(0);
      await tester.pump();
      final afterDisconnect = f.reads;
      await tester.pump(const Duration(seconds: 59));
      expect(f.reads, afterDisconnect);
      await tester.pump(const Duration(seconds: 1));
      expect(f.reads, afterDisconnect + 1);
    } finally {
      f.disposeController();
    }
  });

  testWidgets(
    'push wakes existing reader and coalesces arrivals during readback',
    (tester) async {
      final f = _Fixture();
      addTearDown(f.close);
      expect(await f.controller.refresh(), isTrue);
      expect(f.reads, 1);
      f.hold = true;
      await f.push();
      await tester.pump();
      expect(f.reads, 2);
      expect(
        f.controller.unread.value,
        1,
        reason: 'push counts never optimistically clear authoritative unread',
      );
      await f.push();
      await f.push();
      await tester.pump();
      expect(f.reads, 2);
      f.hold = false;
      f.read = true;
      await f.answer(f.pending!);
      await tester.pump();
      expect(
        f.reads,
        3,
        reason: 'one trailing read reconciles all signals received while busy',
      );
      expect(f.controller.unread.value, 0);
      expect(f.controller.items.single.read, isTrue);
    },
  );

  testWidgets('unknown payloads and stale generations do not wake inbox', (
    tester,
  ) async {
    final f = _Fixture();
    addTearDown(f.close);
    expect(await f.controller.refresh(), isTrue);
    await f.push(payload: const {});
    await f.push(payload: const {'schemaVersion': 2, 'scmPushHealthy': true});
    await f.push(payload: const {'schemaVersion': 1, 'scmPushHealthy': null});
    await f.push(
      payload: const {
        'schemaVersion': 1,
        'scmPushHealthy': true,
        'raw': 'ignored',
      },
    );
    await f.push(generation: 0);
    await tester.pump();
    expect(f.reads, 1);
    await f.push(healthy: false);
    await tester.pump();
    expect(
      f.reads,
      2,
      reason: 'disconnect reconciles via the same REST reader',
    );
  });

  testWidgets(
    'Relay retains 60-second polling even when SCM source is healthy',
    (tester) async {
      final f = _Fixture();
      addTearDown(f.close);
      // The periodic Relay timer must be cancelled inside the test body:
      // addTearDown runs after the pending-timer invariant check.
      try {
        f.controller.start();
        await tester.pump();
        expect(f.reads, 1);
        await tester.pump(const Duration(seconds: 59));
        expect(f.reads, 1);
        await tester.pump(const Duration(seconds: 1));
        expect(
          f.reads,
          2,
          reason: 'Host alone applies the five-minute healthy SCM page cache',
        );
        await f.push(healthy: false);
        await tester.pump();
        expect(f.reads, 3);
        await tester.pump(const Duration(seconds: 60));
        expect(f.reads, 4);
      } finally {
        f.disposeController();
      }
    },
  );
}
