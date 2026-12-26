import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/game_log/local_game_log_setup_panel.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../onboarding/bridge_onboarding_adapter_test.dart' show wire;

void main() {
  for (final (evidence, code, reason) in [
    (
      'failed',
      'firstUse.unavailable',
      'The log could not be read. Check its location and read permissions, then retry.',
    ),
    (
      'conflict',
      'firstUse.evidence_required',
      'Different game identities were found. Check the log source and try again.',
    ),
    (
      'missing',
      'firstUse.evidence_required',
      'No usable Handle found. Enter the game once',
    ),
  ]) {
    for (final logReady in [true, false]) {
      testWidgets('settings evidence $evidence (logReady=$logReady)', (
        tester,
      ) async {
        final payload = wire();
        (payload['facts']! as Map<String, Object?>).addAll({
          'logReady': logReady,
          'logCandidates': null,
          'evidence': evidence,
          'scopeChecked': true,
          'handle': null,
        });
        await pumpLogEvidence(tester, payload);
        final expected = logReady ? findsOneWidget : findsNothing;
        expect(find.textContaining(code), expected);
        expect(find.textContaining(reason), expected);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final confirmed in [false, true]) {
    testWidgets('confirming says it starts listening (confirmed=$confirmed)', (
      tester,
    ) async {
      final payload = wire();
      (payload['facts']! as Map<String, Object?>).addAll({
        'localIdentityConfirmed': confirmed,
      });
      await pumpLogEvidence(tester, payload);
      expect(
        find.text('Confirming turns log listening on.'),
        confirmed ? findsNothing : findsOneWidget,
      );
    });
  }

  for (final allowOnlineSetup in [false, true]) {
    testWidgets('unfinished setup retries in panel (online=$allowOnlineSetup)', (
      tester,
    ) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 7,
      );
      session.acceptHostCapabilities(['onboarding.firstUse.v1']);
      final payload = wire();
      final facts = payload['facts']! as Map<String, Object?>;
      facts.addAll({
        'localIdentityConfirmed': true,
        'logSetupPending': true,
        'onlineSetupPending': allowOnlineSetup,
      });
      final actions = <String>[];
      final subscription = pair.host.incoming.listen((request) {
        if (request.messageType != 'request') return;
        if (request.name == 'onboarding.execute') {
          final action = request.payload['action']! as String;
          actions.add(action);
          if (action == 'finishLogSetup') facts['logSetupPending'] = false;
        }
        unawaited(
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: 7,
              status: 'ok',
              payload: payload,
            ),
          ),
        );
      });
      var confirmed = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark),
            const Locale('en', 'US'),
          ),
          home: Scaffold(
            body: LocalGameLogSetupPanel(
              session: session,
              allowOnlineSetup: allowOnlineSetup,
              onConfirmed: () async {
                confirmed++;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const explanation =
          "Your game log is confirmed, but the statistics setting hasn't been saved yet.";
      expect(find.text(explanation), findsOneWidget);
      expect(
        find.byKey(const Key('local-settings-confirm-handle')),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('local-settings-refresh-log')));
      await tester.pumpAndSettle();
      expect(actions, ['locateLogs', 'locateLogs']);
      expect(find.text(explanation), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('local-settings-finish-log-setup')),
      );
      await tester.pumpAndSettle();
      expect(actions, ['locateLogs', 'locateLogs', 'finishLogSetup']);
      expect(find.text(explanation), findsNothing);
      expect(confirmed, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await subscription.cancel();
        await session.close();
        await pair.host.close();
      });
    });
  }
  for (final (evidence, handle, evidenceKey, shouldConfirm) in [
    ('candidate', 'Pilot-Example', 'fixture-evidence-0001', true),
    ('candidate', 'pilot-example', 'fixture-evidence-0001', true),
    ('candidate', 'Pilot-Example', 'fixture-evidence-0002', true),
    ('candidate', 'Pilot-Changed', 'fixture-evidence-0002', false),
    ('checking', null, null, false),
    ('missing', null, null, false),
  ]) {
    testWidgets('confirm refreshes expired evidence: $evidence / $handle', (
      tester,
    ) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 7,
      );
      session.acceptHostCapabilities(['onboarding.firstUse.v1']);
      var payload = wire();
      var expired = false;
      var confirmed = 0;
      final requests = <String>[];
      final subscription = pair.host.incoming.listen((request) {
        if (request.messageType != 'request') return;
        expectSync(request.accountContext, isNull);
        if (request.name == 'onboarding.read') {
          requests.add('read');
          if (expired) {
            payload = wire()..['stateKey'] = 'fixture-expired-state-01';
            (payload['facts']! as Map<String, Object?>).addAll({
              'evidence': 'checking',
              'evidenceKey': null,
              'handle': null,
              'origin': null,
              'observedAt': null,
              'requiresFreshEvidence': true,
            });
          }
        } else {
          expectSync(request.name, 'onboarding.execute');
          final action = request.payload['action']! as String;
          requests.add(action);
          final checkpoint =
              request.payload['checkpoint']! as Map<String, Object?>;
          if (action == 'refresh') {
            expectSync(
              request.payload['expectedStateKey'],
              'fixture-expired-state-01',
            );
            expectSync(checkpoint['evidenceKey'], isNull);
            expectSync(checkpoint['sourceKey'], 'fixture-source-live-1');
            payload = wire()..['stateKey'] = 'fixture-refreshed-state-01';
            (payload['facts']! as Map<String, Object?>).addAll({
              'evidence': evidence,
              'evidenceKey': evidenceKey,
              'handle': handle,
              'requiresFreshEvidence': evidence == 'checking',
              if (evidence != 'candidate') 'origin': null,
              if (evidence != 'candidate') 'observedAt': null,
            });
          } else if (action == 'confirmHandle') {
            expectSync(shouldConfirm, isTrue);
            expectSync(
              request.payload['expectedStateKey'],
              'fixture-refreshed-state-01',
            );
            expectSync(checkpoint['step'], 'identity');
            expectSync(checkpoint['evidenceKey'], evidenceKey);
            expectSync(checkpoint['sourceKey'], 'fixture-source-live-1');
            final facts = payload['facts']! as Map<String, Object?>;
            facts['localIdentityConfirmed'] = true;
          } else {
            expectSync(action, 'locateLogs');
          }
        }
        unawaited(
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: 7,
              status: 'ok',
              payload: payload,
            ),
          ),
        );
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await subscription.cancel();
          await session.close();
          await pair.host.close();
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark),
            const Locale('en', 'US'),
          ),
          home: Scaffold(
            body: LocalGameLogSetupPanel(
              session: session,
              onConfirmed: () async {
                confirmed++;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pilot-Example'), findsOneWidget);
      requests.clear();
      expired = true;
      await tester.tap(find.byKey(const Key('local-settings-confirm-handle')));
      await tester.pumpAndSettle();
      expect(requests, ['read', 'refresh', if (shouldConfirm) 'confirmHandle']);
      expect(confirmed, shouldConfirm ? 1 : 0);
      expect(
        find.text('Pilot-Example'),
        handle == 'Pilot-Example' ? findsOneWidget : findsNothing,
      );
      if (handle != null) expect(find.text(handle), findsOneWidget);
      expect(
        find.textContaining('firstUse.evidence_changed'),
        shouldConfirm ? findsNothing : findsOneWidget,
      );
      if (!shouldConfirm) {
        expect(
          find.textContaining('Close the game before selecting the log again.'),
          findsOneWidget,
        );
      }
      expect(
        find.byKey(const Key('local-settings-confirm-handle')),
        evidence == 'candidate' && !shouldConfirm
            ? findsOneWidget
            : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'signed-out settings show candidate errors and confirm a selected log',
    (tester) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 7,
      );
      session.acceptHostCapabilities(['onboarding.firstUse.v1']);
      final actions = <String>[];
      var payload = wire();
      var selectionAttempts = 0;
      (payload['facts']! as Map<String, Object?>).addAll({
        'eligibility': 'returning',
        'sourceKey': null,
        'evidenceKey': null,
        'version': null,
        'logReady': false,
        'logDeferred': true,
        'evidence': 'unavailable',
        'origin': null,
        'handle': null,
        'observedAt': null,
      });
      payload['completed'] = <String, Object?>{
        'step': 'summary',
        'mode': 'local',
        'sourceKey': null,
        'evidenceKey': null,
      };
      final subscription = pair.host.incoming.listen((request) {
        if (request.messageType != 'request') return;
        if (request.accountContext != null) {
          throw StateError('Local settings sent an account context');
        }
        BridgeErrorBody? error;
        if (request.name == 'onboarding.execute') {
          final action = request.payload['action']! as String;
          actions.add(action);
          if (action == 'locateLogs') {
            (payload['facts']! as Map<String, Object?>)['logCandidates'] = [
              {'path': r'C:\Games\LIVE\Game.log', 'version': 'LIVE'},
            ];
          }
          if (action == 'selectLog') {
            expect(request.payload['candidateIndex'], 0);
            if (selectionAttempts++ == 0) {
              error = const BridgeErrorBody(
                code: 'firstUse.log_unreadable',
                message: 'Host message',
                retryable: false,
              );
            } else {
              payload = wire();
              (payload['facts']! as Map<String, Object?>)['logCandidates'] =
                  null;
            }
          }
          if (action == 'confirmHandle') {
            (payload['facts']!
                    as Map<String, Object?>)['localIdentityConfirmed'] =
                true;
          }
        } else {
          if (request.name != 'onboarding.read') {
            throw StateError('Unexpected settings request');
          }
        }
        unawaited(
          pair.host.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: 7,
              status: error == null ? 'ok' : 'error',
              payload: error == null ? payload : const {},
              error: error,
            ),
          ),
        );
      });
      var confirmed = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark),
            const Locale('en', 'US'),
          ),
          home: Scaffold(
            body: LocalGameLogSetupPanel(
              session: session,
              onConfirmed: () async {
                confirmed++;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('local-settings-select-log')),
        findsOneWidget,
      );
      final candidate = find.byKey(const Key('game-log-use-candidate'));
      await tester.tap(candidate);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Another program is using the game log'),
        findsOneWidget,
      );
      expect(find.textContaining('firstUse.log_unreadable'), findsOneWidget);
      await tester.tap(candidate);
      await tester.pumpAndSettle();
      expect(find.text('Pilot-Example'), findsOneWidget);
      expect(find.text('Game log selected'), findsOneWidget);
      expect(
        find.text('Log checks are incomplete. Check again.'),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('local-settings-confirm-handle')));
      await tester.pumpAndSettle();
      expect(actions, [
        'locateLogs',
        'selectLog',
        'selectLog',
        'refresh',
        'confirmHandle',
      ]);
      expect(confirmed, 1);
      expect(
        find.byKey(const Key('local-settings-confirm-handle')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await subscription.cancel();
        await session.close();
        await pair.host.close();
      });
    },
  );
}

Future<void> pumpLogEvidence(
  WidgetTester tester,
  Map<String, Object?> payload,
) async {
  final pair = InMemoryBridgeConnection.createPair();
  final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 7,
  );
  session.acceptHostCapabilities(['onboarding.firstUse.v1']);
  final subscription = pair.host.incoming.listen((request) {
    if (request.messageType != 'request') return;
    // Answer every panel request with the same observation; an unanswered
    // request would leave its bridge timeout pending.
    unawaited(
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: 7,
          status: 'ok',
          payload: payload,
        ),
      ),
    );
  });
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await subscription.cancel();
      await session.close();
      await pair.host.close();
    });
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        const Locale('en', 'US'),
      ),
      home: Scaffold(body: LocalGameLogSetupPanel(session: session)),
    ),
  );
  await tester.pumpAndSettle();
}
