import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/bridge_account_adapter.dart';
import 'package:starbridge_flutter/features/hangar/bridge_local_hangar.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_adapter.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  test('row #10: moved consumers reject generation changes together', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final requests = <BridgeEnvelope>[];
    final subscription = pair.host.incoming.listen(requests.add);
    addTearDown(() async {
      await session.close();
      await subscription.cancel();
      await pair.host.close();
    });
    final abandoned = session.beginRequest(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    final first = session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    final second = session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
      timeout: const Duration(seconds: 60),
    );
    final errors = Future.wait([
      expectLater(first, throwsA(isA<BridgeStaleGenerationException>())),
      expectLater(second, throwsA(isA<BridgeStaleGenerationException>())),
    ]);
    final cancelled = expectLater(
      abandoned.future,
      throwsA(isA<BridgeCancelledException>()),
    );
    await session.abandonAccountRead(abandoned);
    await cancelled;
    await Future<void>.delayed(Duration.zero);
    expect(requests.map((r) => r.name), [
      'account.getCurrent',
      'bridge.cancel',
      'account.getCurrent',
    ]);
    await pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'account.changed',
        sessionGeneration: 2,
        sequence: 0,
        payload: const {'schemaVersion': 1},
      ),
    );
    await errors;
    expect(session.activeGeneration, 2);
    expect(requests, hasLength(3));
  });
  test('different snapshot payloads remain ordering boundaries', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final requests = <BridgeEnvelope>[];
    final subscription = pair.host.incoming.listen((request) {
      requests.add(request);
      unawaited(pair.host.send(_ok(request)));
    });
    final reads = [
      session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      ),
      session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1, 'different': true},
      ),
      session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
        timeout: const Duration(seconds: 60),
      ),
    ];
    await Future.wait(reads);
    expect(requests, hasLength(3));
    await session.close();
    await subscription.cancel();
    await pair.host.close();
  });
  test(
    'startup account, fleet and hangar consumers share one host read',
    () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      final account = BridgeAccountAdapter(session);
      final fleet = BridgeOfficialFleetAdapter(session);
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen(requests.add);
      final accountRead = account.read();
      final fleetRead = fleet.read();
      final hangarRead = expectLater(
        BridgeLocalHangar(session).read(),
        throwsA(isA<BridgeDisconnectedException>()),
      );
      await Future<void>.delayed(Duration.zero);
      // Capture the verdict, then drain the real adapters even on the red run.
      final count = requests
          .where((request) => request.name == 'account.getCurrent')
          .length;
      await session.close();
      await Future.wait<Object?>([accountRead, fleetRead, hangarRead]);
      await account.close();
      await fleet.close();
      await subscription.cancel();
      await pair.host.close();
      expect(
        count,
        1,
        reason:
            'real startup consumers must not queue duplicate account snapshots',
      );
    },
  );

  test(
    'row #1: no replacement is sent if the last subscriber abandons',
    () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      final account = BridgeAccountAdapter(session);
      final requests = <BridgeEnvelope>[];
      BridgeEnvelope? stalledRequest;
      var cancelled = false;
      final subscription = pair.host.incoming.listen((request) {
        requests.add(request);
        if (request.name == 'account.getCurrent') {
          if (stalledRequest == null) {
            stalledRequest = request;
          } else if (cancelled) {
            unawaited(pair.host.send(_signedOut(request)));
          }
        } else if (request.name == 'bridge.cancel' &&
            request.payload['targetCorrelationId'] ==
                stalledRequest?.correlationId) {
          cancelled = true;
          unawaited(pair.host.send(_cancelled(stalledRequest!)));
        }
      });
      addTearDown(() async {
        await account.close();
        await session.close();
        await subscription.cancel();
        await pair.host.close();
      });
      final stalled = account.read();
      await Future<void>.delayed(Duration.zero);
      account.abandonStalledRead();
      await Future<void>.delayed(Duration.zero);
      expect(requests.map((r) => r.name), [
        'account.getCurrent',
        'bridge.cancel',
      ]);
      final retry = account.read();
      await Future<void>.delayed(Duration.zero);
      final reads = requests.where((r) => r.name == 'account.getCurrent');
      expect(reads, hasLength(2));
      expect(reads.last.correlationId, isNot(reads.first.correlationId));
      expect(
        requests.where(
          (r) =>
              r.name == 'bridge.cancel' &&
              r.payload['targetCorrelationId'] == reads.first.correlationId,
        ),
        hasLength(1),
        reason: 'the Host is told to cancel the stalled read',
      );
      expect((await stalled).failure?.code, 'bridge.cancelled');
      final result = await retry;
      expect(result.outcome, AccountActionOutcome.completed);
      expect(result.snapshot?.sessionState, AccountSessionState.signedOut);
    },
  );

  testWidgets(
    'row #1: retry and the remaining subscribers share one replacement',
    (tester) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
        requestTimeout: const Duration(minutes: 1),
      );
      final account = BridgeAccountAdapter(session);
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen(requests.add);
      addTearDown(() async {
        await account.close();
        await session.close();
        await subscription.cancel();
        await pair.host.close();
      });
      final stalled = account.read();
      final subscribers = Future.wait([
        for (var i = 0; i < 2; i++)
          session.request(
            'account.getCurrent',
            payload: const {'schemaVersion': 1},
          ),
      ]);
      await tester.pump(const Duration(seconds: 16));
      final reads = requests.where((r) => r.name == 'account.getCurrent');
      expect(reads, hasLength(1));
      final first = reads.single;

      account.abandonStalledRead();
      final retry = account.read();
      await pair.host.send(_cancelled(first));
      await tester.pump();
      expect(reads, hasLength(2));
      expect(reads.last.correlationId, isNot(first.correlationId));
      expect(
        requests
            .where((r) => r.name == 'bridge.cancel')
            .map((r) => r.payload['targetCorrelationId']),
        [first.correlationId],
      );
      await pair.host.send(_signedOut(reads.last));
      await tester.pump();
      expect((await subscribers).map((r) => r.correlationId), [
        reads.last.correlationId,
        reads.last.correlationId,
      ]);
      expect((await stalled).failure?.code, 'bridge.cancelled');
      expect((await retry).outcome, AccountActionOutcome.completed);
    },
  );

  test(
    'row #1: abandoning a retired read preserves the newer snapshot',
    () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen(requests.add);
      addTearDown(() async {
        await session.close();
        await subscription.cancel();
        await pair.host.close();
      });
      const schema = {'schemaVersion': 1};
      final stalled = session.beginRequest(
        'account.getCurrent',
        payload: schema,
      );
      final oldPeer = session.request('account.getCurrent', payload: schema);
      final boundary = session.request(
        'account.getCurrent',
        payload: {...schema, 'different': true},
      );
      final newer = session.request('account.getCurrent', payload: schema);
      final cancelled = expectLater(
        stalled.future,
        throwsA(isA<BridgeCancelledException>()),
      );

      await session.abandonAccountRead(stalled);
      final newPeer = session.request('account.getCurrent', payload: schema);
      await cancelled;
      await Future<void>.delayed(Duration.zero);
      expect(requests.map((r) => r.name), [
        'account.getCurrent',
        'account.getCurrent',
        'account.getCurrent',
        'bridge.cancel',
        'account.getCurrent',
      ]);
      expect(
        requests[3].payload['targetCorrelationId'],
        requests[0].correlationId,
      );
      for (final index in [1, 2, 4]) {
        await pair.host.send(_ok(requests[index]));
      }
      await boundary;
      expect((await newer).correlationId, requests[2].correlationId);
      expect((await newPeer).correlationId, requests[2].correlationId);
      expect((await oldPeer).correlationId, requests[4].correlationId);
    },
  );

  testWidgets('row #2: direct sign-in leaves the moved subscriber waiting', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
      requestTimeout: const Duration(minutes: 1),
    );
    final account = BridgeAccountAdapter(session);
    final requests = <BridgeEnvelope>[];
    final subscription = pair.host.incoming.listen(requests.add);
    addTearDown(() async {
      await account.close();
      await session.close();
      await subscription.cancel();
      await pair.host.close();
    });
    final stalled = account.read();
    final subscriber = session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    await tester.pump(const Duration(seconds: 16));
    final first = requests.single;

    account.abandonStalledRead();
    final login = account.execute(const BeginAccountLogin());
    await pair.host.send(_cancelled(first));
    await tester.pump();

    expect(requests.map((r) => r.name), [
      'account.getCurrent',
      'bridge.cancel',
      'account.getCurrent',
      'account.login',
    ]);
    expect(requests[1].payload['targetCorrelationId'], first.correlationId);
    final replacement = requests[2];
    expect(replacement.correlationId, isNot(first.correlationId));
    expect((await stalled).failure?.code, 'bridge.cancelled');
    await pair.host.send(_signedOut(replacement));
    await tester.pump();
    expect((await subscriber).correlationId, replacement.correlationId);
    await pair.host.send(_cancelled(requests.last));
    await tester.pump();
    await login;
  });

  testWidgets('rows #3 and #5: retry, sign in, then cancel sign-in', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
      requestTimeout: const Duration(minutes: 1),
    );
    final account = BridgeAccountAdapter(session);
    final module = createAccountModule(account);
    final requests = <BridgeEnvelope>[];
    final subscription = pair.host.incoming.listen(requests.add);
    addTearDown(() async {
      module.dispose();
      await account.close();
      await session.close();
      await subscription.cancel();
      await pair.host.close();
    });
    final startup = module.initialize();
    BridgeEnvelope? resolved;
    final subscriber = session
        .request('account.getCurrent', payload: const {'schemaVersion': 1})
        .then((response) => resolved = response);
    await tester.pump(const Duration(seconds: 16));
    final retry = module.refresh();
    await tester.pump();
    expect(requests.map((r) => r.name), [
      'account.getCurrent',
      'bridge.cancel',
      'account.getCurrent',
    ]);

    final login = module.beginLogin();
    await tester.pump();
    expect(requests.map((r) => r.name), [
      'account.getCurrent',
      'bridge.cancel',
      'account.getCurrent',
      'bridge.cancel',
      'account.getCurrent',
      'account.login',
    ]);
    expect(
      requests[1].payload['targetCorrelationId'],
      requests[0].correlationId,
    );
    expect(
      requests[3].payload['targetCorrelationId'],
      requests[2].correlationId,
    );
    expect((await startup).outcome, AccountActionOutcome.stale);
    expect((await retry).outcome, AccountActionOutcome.stale);

    await pair.host.send(_cancelled(requests.last));
    await tester.pump();
    await login;
    expect(resolved, isNull);
    await pair.host.send(_signedOut(requests[4]));
    await tester.pump();
    expect((await subscriber).correlationId, requests[4].correlationId);
    expect(requests, hasLength(6));
  });

  testWidgets('row #1: moved subscribers keep their deadline and own cancel', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final requests = <BridgeEnvelope>[];
    final subscription = pair.host.incoming.listen(requests.add);
    addTearDown(() async {
      await session.close();
      await subscription.cancel();
      await pair.host.close();
    });
    BridgeRequestOperation subscribe({int milliseconds = 100}) =>
        session.beginRequest(
          'account.getCurrent',
          payload: const {'schemaVersion': 1},
          timeout: Duration(milliseconds: milliseconds),
        );
    final abandoned = subscribe();
    final short = subscribe(milliseconds: 40);
    final cancellable = subscribe();
    final survivor = subscribe();
    final abandonedError = expectLater(
      abandoned.future,
      throwsA(isA<BridgeCancelledException>()),
    );
    Object? shortError;
    final shortFinished = short.future.then<void>(
      (_) {},
      onError: (Object error) {
        shortError = error;
      },
    );
    final ownCancel = expectLater(
      cancellable.future,
      throwsA(isA<BridgeCancelledException>()),
    );
    await tester.pump(const Duration(milliseconds: 30));
    await session.abandonAccountRead(abandoned);
    await abandonedError;
    await cancellable.cancel();
    await ownCancel;
    await tester.pump(const Duration(milliseconds: 9));
    expect(shortError, isNull);
    await tester.pump(const Duration(milliseconds: 1));
    expect(shortError, isA<BridgeTimeoutException>());
    await shortFinished;
    expect(requests.map((r) => r.name), [
      'account.getCurrent',
      'bridge.cancel',
      'account.getCurrent',
    ]);
    await pair.host.send(_ok(requests.last));
    await tester.pump();
    expect((await survivor.future).correlationId, requests.last.correlationId);
  });

  test('a Host cancelled response maps to BridgeCancelledException', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final subscription = pair.host.incoming.listen((request) {
      unawaited(pair.host.send(_cancelled(request)));
    });
    addTearDown(() async {
      await session.close();
      await subscription.cancel();
      await pair.host.close();
    });
    await expectLater(
      session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      ),
      throwsA(
        isA<BridgeCancelledException>().having(
          (error) => error.requestName,
          'requestName',
          'account.getCurrent',
        ),
      ),
    );
  });

  testWidgets('later subscriber keeps its full independent timeout', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
      requestTimeout: const Duration(milliseconds: 40),
    );
    final requests = <BridgeEnvelope>[];
    final subscription = pair.host.incoming.listen(requests.add);
    Object? firstError, secondError;
    BridgeEnvelope? secondValue;
    session
        .request('account.getCurrent', payload: const {'schemaVersion': 1})
        .then(
          (_) {},
          onError: (Object error) {
            firstError = error;
          },
        );
    await tester.pump(const Duration(milliseconds: 30));
    session
        .request(
          'account.getCurrent',
          payload: const {'schemaVersion': 1},
          timeout: const Duration(milliseconds: 60),
        )
        .then(
          (value) {
            secondValue = value;
          },
          onError: (Object error) {
            secondError = error;
          },
        );
    await tester.pump(const Duration(milliseconds: 20));
    expect(firstError, isA<BridgeTimeoutException>());
    expect(secondError, isNull);
    expect(
      requests.where((request) => request.name == 'bridge.cancel'),
      isEmpty,
    );
    final count = requests
        .where((request) => request.name == 'account.getCurrent')
        .length;
    await pair.host.send(_ok(requests.first));
    await tester.pump();
    expect(secondError, isNull);
    expect(secondValue, isNotNull);
    await tester.runAsync(() async {
      await session.close();
      await subscription.cancel();
      await pair.host.close();
    });
    expect(count, 1);
  });

  testWidgets('last subscriber timeout retires transport and allows retry', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final requests = <BridgeEnvelope>[];
    final subscription = pair.host.incoming.listen(requests.add);
    Object? firstError, secondError;
    session
        .request(
          'account.getCurrent',
          payload: const {'schemaVersion': 1},
          timeout: const Duration(milliseconds: 20),
        )
        .then(
          (_) {},
          onError: (Object e) {
            firstError = e;
          },
        );
    session
        .request(
          'account.getCurrent',
          payload: const {'schemaVersion': 1},
          timeout: const Duration(milliseconds: 50),
        )
        .then(
          (_) {},
          onError: (Object e) {
            secondError = e;
          },
        );
    await tester.pump(const Duration(milliseconds: 25));
    expect(firstError, isA<BridgeTimeoutException>());
    expect(secondError, isNull);
    expect(
      requests.where((request) => request.name == 'bridge.cancel'),
      isEmpty,
    );
    await tester.pump(const Duration(milliseconds: 30));
    expect(secondError, isA<BridgeTimeoutException>());
    expect(
      requests.where((request) => request.name == 'bridge.cancel'),
      hasLength(1),
    );
    final retry = session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    await tester.pump();
    expect(
      requests.where((request) => request.name == 'account.getCurrent'),
      hasLength(2),
    );
    await pair.host.send(_ok(requests.last));
    await tester.pump();
    await retry;
    await tester.runAsync(() async {
      await session.close();
      await subscription.cancel();
      await pair.host.close();
    });
  });
}

BridgeEnvelope _ok(
  BridgeEnvelope request, {
  Map<String, Object?> payload = const {'schemaVersion': 1},
}) => BridgeEnvelope(
  protocolVersion: 1,
  messageType: 'response',
  name: request.name,
  correlationId: request.correlationId,
  sessionGeneration: request.sessionGeneration,
  payload: payload,
  status: 'ok',
);

BridgeEnvelope _signedOut(BridgeEnvelope request) =>
    _ok(request, payload: const {'schemaVersion': 1, 'state': 'signedOut'});

BridgeEnvelope _cancelled(BridgeEnvelope request) => BridgeEnvelope(
  protocolVersion: request.protocolVersion,
  messageType: 'response',
  name: request.name,
  correlationId: request.correlationId,
  sessionGeneration: request.sessionGeneration,
  accountContext: request.accountContext,
  payload: const {},
  status: 'cancelled',
  error: const BridgeErrorBody(
    code: 'bridge.cancelled',
    message: 'The request was cancelled.',
    retryable: false,
  ),
);
