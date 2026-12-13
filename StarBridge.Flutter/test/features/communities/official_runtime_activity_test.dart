import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/community_activity.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  testWidgets('runtime hint accepts a reply after 14 seconds', (tester) async {
    final h = RuntimeHintHarness();
    addTearDown(h.close);
    var hints = 0;
    final errors = <String>[];
    h.activity.configureHintStrategy(h.strategy(1));
    final subscription = h.activity.changes.stream.listen((_) => hints++);
    final errorSubscription = h.activity.errors.stream.listen(errors.add);
    addTearDown(subscription.cancel);
    addTearDown(errorSubscription.cancel);
    await tester.pump(const Duration(milliseconds: 1));
    final wait = h.waits.single;
    await h.elapse(tester, 14);
    await h.reply(wait, changed: true);
    await tester.pump();
    expect(errors, isEmpty);
    expect(hints, 1);
    expect(h.activity.healthy, isTrue);
    expect(h.waits, hasLength(1));
    await tester.runAsync(subscription.cancel);
  });

  testWidgets('failed waits keep readback at 15 seconds through 32s backoff', (
    tester,
  ) async {
    final h = RuntimeHintHarness();
    addTearDown(h.close);
    var hints = 0;
    var lastRead = h.now;
    final errors = <String>[];
    h.activity.configureHintStrategy(h.strategy(1));
    final subscription = h.activity.changes.stream.listen((_) {
      hints++;
      // Model the member page completing its readback on each hint. Its
      // runtime snapshot expires 30 s after the last successful read.
      lastRead = h.now;
    });
    final errorSubscription = h.activity.errors.stream.listen(errors.add);
    addTearDown(subscription.cancel);
    addTearDown(errorSubscription.cancel);
    await tester.pump(const Duration(milliseconds: 1));
    var failedWaits = 0;
    for (var second = 0; second <= 100; second++) {
      if (h.waits.length > failedWaits) {
        await h.fail(h.waits.last);
        failedWaits++;
        await tester.pump();
      }
      expect(hints, second ~/ 15, reason: 'at $second seconds');
      expect(h.now.difference(lastRead), lessThan(const Duration(seconds: 30)));
      if (second < 100) await h.elapse(tester, 1);
    }
    expect(failedWaits, greaterThanOrEqualTo(6));
    expect(errors, hasLength(failedWaits));
    expect(errors.toSet(), {'unavailable'});
    expect(h.activity.healthy, isFalse);
    await tester.runAsync(subscription.cancel);
  });

  testWidgets('timeout also starts bounded readback while retry is pending', (
    tester,
  ) async {
    final h = RuntimeHintHarness();
    addTearDown(h.close);
    var hints = 0;
    final errors = <String>[];
    h.activity.configureHintStrategy(h.strategy(1));
    final subscription = h.activity.changes.stream.listen((_) => hints++);
    final errorSubscription = h.activity.errors.stream.listen(errors.add);
    addTearDown(subscription.cancel);
    addTearDown(errorSubscription.cancel);
    await tester.pump(const Duration(milliseconds: 1));
    await h.elapse(tester, 25);
    expect(errors, ['unavailable']);
    expect(hints, 1);
    await h.elapse(tester, 15);
    expect(hints, 2);
    expect(h.waits, hasLength(2));
    await tester.runAsync(subscription.cancel);
  });

  testWidgets(
    'no listeners stop readback and resubscription reconciles first',
    (tester) async {
      final h = RuntimeHintHarness();
      addTearDown(h.close);
      var hints = 0;
      h.activity.configureHintStrategy(h.strategy(1));
      var subscription = h.activity.changes.stream.listen((_) => hints++);
      await tester.pump(const Duration(milliseconds: 1));
      await h.fail(h.waits.single);
      await tester.pump();
      await tester.runAsync(subscription.cancel);
      final waits = h.waits.length;
      await h.elapse(tester, 60);
      expect(hints, 0);
      expect(h.waits, hasLength(waits));
      subscription = h.activity.changes.stream.listen((_) => hints++);
      addTearDown(subscription.cancel);
      await tester.pump();
      expect(hints, 1);
      await tester.runAsync(subscription.cancel);
    },
  );

  testWidgets(
    'heartbeats at 14 seconds do not postpone the 15 second readback',
    (tester) async {
      final h = RuntimeHintHarness();
      addTearDown(h.close);
      var hints = 0;
      h.activity.configureHintStrategy(h.strategy(1));
      final subscription = h.activity.changes.stream.listen((_) => hints++);
      addTearDown(subscription.cancel);
      await tester.pump(const Duration(milliseconds: 1));
      // Each wait answers after 14 s with changed=false: no heartbeat reaches the
      // 15 s reconcile gate, so only the independent deadline may read.
      await h.elapse(tester, 14);
      await h.reply(h.waits.last, changed: false);
      await tester.pump();
      expect(hints, 0);
      await h.elapse(tester, 1);
      expect(hints, 1);
      await h.elapse(tester, 13);
      await h.reply(h.waits.last, changed: false);
      await tester.pump();
      expect(hints, 1);
      await h.elapse(tester, 2);
      expect(hints, 2);
      await tester.runAsync(subscription.cancel);
    },
  );

  testWidgets('hidden subscribed page stops waits and readback until resumed', (
    tester,
  ) async {
    var visible = true;
    final h = RuntimeHintHarness(visible: () => visible);
    addTearDown(h.close);
    var hints = 0;
    h.activity.configureHintStrategy(h.strategy(1));
    final subscription = h.activity.changes.stream.listen((_) => hints++);
    addTearDown(subscription.cancel);
    await tester.pump(const Duration(milliseconds: 1));
    await h.fail(h.waits.single);
    await tester.pump();
    await h.elapse(tester, 15);
    expect(hints, 1);
    final old = h.waits.last;
    visible = false;
    h.activity.reconcileAdmission();
    final waits = h.waits.length;
    await h.reply(old, changed: true);
    await h.elapse(tester, 60);
    expect(h.activity.changes.hasListener, isTrue);
    expect(hints, 1);
    expect(h.waits, hasLength(waits));
    visible = true;
    h.activity.reconcileAdmission();
    await tester.pump();
    expect(hints, 2);
    await tester.pump(const Duration(milliseconds: 1));
    expect(h.waits, hasLength(waits + 1));
    await tester.runAsync(subscription.cancel);
  });

  testWidgets('initially hidden page waits for foreground readback', (
    tester,
  ) async {
    var visible = false;
    final h = RuntimeHintHarness(visible: () => visible);
    addTearDown(h.close);
    var hints = 0;
    h.activity.configureHintStrategy(h.strategy(1));
    final subscription = h.activity.changes.stream.listen((_) => hints++);
    addTearDown(subscription.cancel);
    await h.elapse(tester, 60);
    expect(hints, 0);
    expect(h.waits, isEmpty);
    visible = true;
    h.activity.reconcileAdmission();
    await tester.pump();
    expect(hints, 1);
    await tester.runAsync(subscription.cancel);
  });

  testWidgets('local mode stops without fallback readback', (tester) async {
    final h = RuntimeHintHarness();
    addTearDown(h.close);
    var hints = 0;
    h.activity.configureHintStrategy(h.strategy(1));
    final subscription = h.activity.changes.stream.listen((_) => hints++);
    addTearDown(subscription.cancel);
    await tester.pump(const Duration(milliseconds: 1));
    await h.fail(h.waits.single, code: 'account.local_mode');
    await tester.pump();
    await h.elapse(tester, 60);
    expect(hints, 0);
    expect(h.waits, hasLength(1));
    await tester.runAsync(subscription.cancel);
  });

  testWidgets('successful recovery keeps one 15 second readback deadline', (
    tester,
  ) async {
    final h = RuntimeHintHarness();
    addTearDown(h.close);
    var hints = 0;
    h.activity.configureHintStrategy(h.strategy(1));
    final subscription = h.activity.changes.stream.listen((_) => hints++);
    addTearDown(subscription.cancel);
    await tester.pump(const Duration(milliseconds: 1));
    await h.fail(h.waits.single);
    await tester.pump();
    await h.elapse(tester, 2);
    await h.reply(h.waits.last, changed: false);
    await tester.pump();
    expect(hints, 1); // Reconnect readback, even for a false heartbeat.
    await h.elapse(tester, 15);
    expect(hints, 2); // One deadline re-armed by the readback, never a second.
    await h.elapse(tester, 14);
    expect(hints, 2);
    await tester.runAsync(subscription.cancel);
  });

  testWidgets(
    'runtime hint heartbeat is silent and existing bounded reconciliation closes the read-wait gap',
    (tester) async {
      final h = RuntimeHintHarness();
      addTearDown(h.close);
      var hints = 0;
      h.activity.configureHintStrategy(h.strategy(1));
      final subscription = h.activity.changes.stream.listen((_) => hints++);
      addTearDown(subscription.cancel);
      await tester.pump(const Duration(milliseconds: 1));
      expect(h.waits, hasLength(1));
      expect(
        h.waits.single.payload.keys,
        unorderedEquals([
          'schemaVersion',
          'sourceRef',
          'search',
          'filter',
          'pageNumber',
          'pageSize',
        ]),
      );
      await h.reply(h.waits.last, changed: false);
      await tester.pump();
      expect(hints, 0);
      await tester.pump(const Duration(milliseconds: 150));
      h.now = h.now.add(const Duration(seconds: 8));
      await tester.pump(const Duration(seconds: 8));
      await h.reply(h.waits.last, changed: false);
      await tester.pump();
      expect(hints, 0);
      await tester.pump(const Duration(milliseconds: 150));
      h.now = h.now.add(const Duration(seconds: 8));
      await tester.pump(const Duration(seconds: 8));
      await h.reply(h.waits.last, changed: false);
      await tester.pump();
      expect(hints, 1);
      await tester.pump(const Duration(milliseconds: 150));
      await h.reply(h.waits.last, changed: true);
      await tester.pump();
      expect(hints, 2);
      await tester.runAsync(subscription.cancel);
    },
  );
  testWidgets(
    'query replacement cancels the old wait and ignores its late hint',
    (tester) async {
      final h = RuntimeHintHarness();
      addTearDown(h.close);
      var hints = 0;
      h.activity.configureHintStrategy(h.strategy(1));
      final subscription = h.activity.changes.stream.listen((_) => hints++);
      addTearDown(subscription.cancel);
      await tester.pump(const Duration(milliseconds: 1));
      final old = h.waits.single;
      h.activity.configureHintStrategy(h.strategy(2));
      await tester.pump(const Duration(milliseconds: 1));
      expect(h.waits.last.payload['pageNumber'], 2);
      await h.reply(old, changed: true);
      await tester.pump();
      expect(hints, 0);
      await h.reply(h.waits.last, changed: true);
      await tester.pump();
      expect(hints, 1);
      expect(h.cancels, greaterThanOrEqualTo(1));
      await tester.runAsync(subscription.cancel);
    },
  );
  testWidgets(
    'new Ready capability reuses the worker without permanent unsupported construction',
    (tester) async {
      final h = RuntimeHintHarness(capable: false);
      addTearDown(h.close);
      h.activity.configureHintStrategy(h.strategy(1));
      final subscription = h.activity.changes.stream.listen((_) {});
      addTearDown(subscription.cancel);
      await tester.pump(const Duration(milliseconds: 1));
      expect(h.waits, isEmpty);
      h.session.acceptHostCapabilities(['officialFleet.runtimeActivity']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(h.waits, hasLength(1));
      await tester.runAsync(subscription.cancel);
    },
  );
}

final class RuntimeHintHarness {
  RuntimeHintHarness({bool capable = true, bool Function()? visible}) {
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    session.acceptHostCapabilities(
      capable ? ['officialFleet.runtimeActivity'] : [],
    );
    activity = CommunityActivity(session, now: () => now, visible: visible);
    host = pair.host.incoming.listen((r) {
      if (r.name == 'account.getCurrent') {
        unawaited(
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: r.name,
              correlationId: r.correlationId,
              sessionGeneration: r.sessionGeneration,
              accountContext: owner,
              status: 'ok',
              payload: const {'schemaVersion': 1, 'state': 'signedIn'},
            ),
          ),
        );
      } else if (r.name == 'officialFleet.waitRuntimeActivity') {
        waits.add(r);
      } else if (r.name == 'bridge.cancel') {
        cancels++;
      }
    });
  }
  static const owner = BridgeAccountContext(
    environment: 'fixture',
    authority: 'scm',
    subject: 'synthetic',
  );
  final pair = InMemoryBridgeConnection.createPair();
  late final BridgeClientSession session;
  late final CommunityActivity activity;
  late final StreamSubscription<BridgeEnvelope> host;
  final waits = <BridgeEnvelope>[];
  int cancels = 0;
  DateTime now = DateTime.utc(2026);
  Future<void> elapse(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> fail(BridgeEnvelope r, {String code = 'bridge.unavailable'}) =>
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: r.name,
          correlationId: r.correlationId,
          sessionGeneration: r.sessionGeneration,
          accountContext: owner,
          status: 'error',
          payload: const {},
          error: BridgeErrorBody(
            code: code,
            message: 'fixture',
            retryable: true,
          ),
        ),
      );

  CommunityActivityHintStrategy strategy(int page) =>
      CommunityActivityHintStrategy(
        sourceRef: 'officialFleet:7',
        command: 'officialFleet.waitRuntimeActivity',
        capability: 'officialFleet.runtimeActivity',
        payload: {
          'schemaVersion': 2,
          'sourceRef': 'officialFleet:7',
          'search': '',
          'filter': 'all',
          'pageNumber': page,
          'pageSize': 50,
        },
      );
  Future<void> reply(BridgeEnvelope r, {required bool changed}) =>
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: r.name,
          correlationId: r.correlationId,
          sessionGeneration: r.sessionGeneration,
          accountContext: owner,
          status: 'ok',
          payload: {
            'schemaVersion': 2,
            'sourceRef': 'officialFleet:7',
            'changed': changed,
          },
        ),
      );
  Future<void> close() async {
    await activity.close();
    await host.cancel();
    await session.close();
    await pair.host.close();
  }
}
