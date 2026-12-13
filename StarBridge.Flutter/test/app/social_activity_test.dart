import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/social_activity.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../features/friends/friends_test.dart' show PendingPort, ready;

class _SocialFriendsPort extends PendingPort implements FriendsActivityPort {
  _SocialFriendsPort(this.changes);

  @override
  final Stream<void> changes;
}

void main() {
  testWidgets(
    'malformed cursor backs off and account changes discard old waits',
    (tester) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      session.acceptHostCapabilities(['social.wait']);
      const owner = BridgeAccountContext(
        environment: 'fixture',
        authority: 'starbridge-relay-test',
        subject: 'fixture',
      );
      final waits = <BridgeEnvelope>[];
      var wakes = 0;
      final directWakes = <List<String>?>[];
      final directSubscription = directMessageActivityChanges(session)
          .listen(directWakes.add);
      Future<void> respond(
        BridgeEnvelope request,
        Map<String, Object?> payload,
      ) => pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          accountContext: owner,
          status: 'ok',
          payload: payload,
        ),
      );
      final host = pair.host.incoming.listen((request) {
        if (request.name == 'account.getCurrent') {
          unawaited(
            respond(request, {'schemaVersion': 1, 'state': 'legacySignedIn'}),
          );
        } else if (request.name == 'social.wait') {
          waits.add(request);
        }
      });
      final subscription = socialActivityChanges(session)
          .listen((_) => wakes++);
      final source = SocialActivity(session);
      addTearDown(() async {
        source.dispose();
        await subscription.cancel();
        await directSubscription.cancel();
        await host.cancel();
        await session.close();
        await pair.host.close();
      });
      await tester.pump(const Duration(milliseconds: 1));
      await respond(waits.single, {
        'schemaVersion': 1,
        'instance': 'invalid',
        'version': 0,
      });
      await tester.pump();
      expect(wakes, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(waits, hasLength(1));
      await tester.pump(const Duration(seconds: 1));
      expect(waits, hasLength(2));
      final old = waits.last;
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
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(waits.last.sessionGeneration, 2);
      expect(waits.last.payload['instance'], '');
      expect(waits.last.payload['version'], -1);
      await respond(old, {
        'schemaVersion': 1,
        'instance': 'a' * 32,
        'version': 5,
        'directMessagesOnly': true,
        'directMessageTargets': ['old-account'],
        'directMessagesPushHealthy': true,
      });
      await tester.pump();
      expect(wakes, 0);
      expect(directWakes, isEmpty);
      expect(directMessagePushHealthy(session), isFalse);
      await respond(waits.last, {
        'schemaVersion': 1,
        'instance': 'b' * 32,
        'version': 0,
      });
      await tester.pump();
      expect(wakes, 1);
      await tester.pump(const Duration(milliseconds: 100));
      await respond(waits.last, {
        'schemaVersion': 1,
        'instance': 'b' * 32,
        'version': 1,
        'directMessagesOnly': true,
        'directMessageTargets': ['current-ref'],
        'directMessagesPushHealthy': true,
      });
      await tester.pump();
      expect(directWakes, [
        null,
        ['current-ref'],
      ]);
      expect(directMessagePushHealthy(session), isTrue);
      source.dispose();
      await tester.pump();
    },
  );
  testWidgets('a recovered friend wait reconciles an unchanged cursor once', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    )..acceptHostCapabilities(['social.wait']);
    const owner = BridgeAccountContext(
      environment: 'fixture',
      authority: 'starbridge-relay-test',
      subject: 'fixture',
    );
    final waits = <BridgeEnvelope>[];
    var wakes = 0;
    Future<void> respond(
      BridgeEnvelope request,
      Map<String, Object?> payload,
    ) => pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: 1,
        accountContext: owner,
        status: 'ok',
        payload: payload,
      ),
    );
    final host = pair.host.incoming.listen((request) {
      if (request.name == 'account.getCurrent') {
        unawaited(
          respond(request, {'schemaVersion': 1, 'state': 'legacySignedIn'}),
        );
      } else if (request.name == 'social.wait') {
        waits.add(request);
      }
    });
    final subscription = socialActivityChanges(session).listen((_) => wakes++);
    final port = _SocialFriendsPort(socialActivityChanges(session));
    Map<String, Object?> view = {};
    final rowCounts = <int>[];
    final windowSession = MenuFriendsSession(port, (next) {
      view = next;
      if (next['state'] == 'ready') {
        rowCounts.add((next['rows'] as List).length);
      }
    });
    // The detached friend window owns the active reader after the page retired.
    windowSession.show(true);
    port.requests.single.complete(ready('Loaded pilot'));
    await tester.pump();
    final source = SocialActivity(session);
    addTearDown(() async {
      source.dispose();
      windowSession.dispose();
      await subscription.cancel();
      await host.cancel();
      await session.close();
      await pair.host.close();
    });
    final cursor = {'schemaVersion': 1, 'instance': 'a' * 32, 'version': 1};
    await tester.pump(const Duration(milliseconds: 1));
    await respond(waits.single, cursor);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(waits, hasLength(2));
    expect(wakes, 1);
    expect(port.requests, hasLength(2));
    port.requests.last.complete(ready('Loaded pilot'));
    await tester.pump();
    expect(view['rows'], hasLength(1));
    await respond(waits.last, {...cursor, 'instance': 'invalid'});
    await tester.pump();
    expect(view['rows'], hasLength(1));
    await tester.pump(const Duration(seconds: 2));
    expect(waits, hasLength(3));
    expect(wakes, 1);
    expect(view['rows'], hasLength(1));
    await respond(waits.last, cursor);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(waits, hasLength(4));
    expect(wakes, 2);
    expect(port.requests, hasLength(3));
    expect(view['rows'], hasLength(1));
    port.requests.last.complete(ready('Recovered pilot'));
    await tester.pump();
    expect(view['rows'], hasLength(1));
    expect(
      ((view['rows'] as List).single as Map)['name'],
      contains('Recovered pilot'),
    );
    expect(rowCounts, everyElement(1));
    await respond(waits.last, cursor);
    await tester.pump();
    expect(wakes, 2);
    source.dispose();
    windowSession.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'one pending social wait wakes subscribers immediately and is cancelled on disposal',
    (tester) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      session.acceptHostCapabilities(['social.wait']);
      const owner = BridgeAccountContext(
        environment: 'fixture',
        authority: 'starbridge-relay-test',
        subject: 'fixture',
      );
      BridgeEnvelope? wait;
      var requests = 0, wakes = 0, cancellations = 0;
      Future<void> respond(
        BridgeEnvelope request,
        Map<String, Object?> payload,
      ) => pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: 1,
          accountContext: owner,
          status: 'ok',
          payload: payload,
        ),
      );
      final host = pair.host.incoming.listen((request) {
        if (request.name == 'account.getCurrent') {
          unawaited(
            respond(request, {'schemaVersion': 1, 'state': 'legacySignedIn'}),
          );
        } else if (request.name == 'social.wait') {
          wait = request;
          requests++;
        } else if (request.name == 'bridge.cancel') {
          cancellations++;
        }
      });
      final subscription = socialActivityChanges(session)
          .listen((_) => wakes++);
      final source = SocialActivity(session);
      addTearDown(() async {
        source.dispose();
        await subscription.cancel();
        await host.cancel();
        await session.close();
        await pair.host.close();
      });
      await tester.pump(const Duration(milliseconds: 1));
      expect(requests, 1);
      await respond(wait!, {
        'schemaVersion': 1,
        'instance': 'a' * 32,
        'version': 0,
      });
      await tester.pump();
      expect(wakes, 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(requests, 2);
      await tester.pump(const Duration(seconds: 1));
      expect(requests, 2);
      await respond(wait!, {
        'schemaVersion': 1,
        'instance': 'a' * 32,
        'version': 1,
      });
      await tester.pump();
      expect(wakes, 2); // No 15-second/60-second refresh delay.
      await tester.pump(const Duration(milliseconds: 100));
      source.dispose();
      await tester.pump();
      expect(cancellations, 1);
    },
  );
}
