import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/exit_application_intent.dart';
import 'package:starbridge_flutter/app/runtime/service_version_notice_surface.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/settings/application_update_status.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/features/settings/application_update_install_guard.dart';

import '../features/settings/service_version_notice_test.dart' show app;

void main() {
  testWidgets('replacement session reads status while old read is pending', (
    tester,
  ) async {
    final oldPair = InMemoryBridgeConnection.createPair();
    final newPair = InMemoryBridgeConnection.createPair();
    final oldSession = BridgeClientSession(
      connection: oldPair.client,
      sessionGeneration: 1,
    );
    final newSession = BridgeClientSession(
      connection: newPair.client,
      sessionGeneration: 2,
    );
    for (final session in [oldSession, newSession]) {
      session.acceptHostCapabilities(['applicationUpdates.autoState']);
    }
    final oldRequests = <BridgeEnvelope>[];
    final newRequests = <BridgeEnvelope>[];
    final oldSubscription = oldPair.host.incoming.listen(oldRequests.add);
    final newSubscription = newPair.host.incoming.listen((request) {
      newRequests.add(request);
      if (request.name != 'applicationUpdates.autoState') return;
      unawaited(
        newPair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: 2,
            status: 'ok',
            payload: const {
              'schemaVersion': 1,
              'currentVersionBlocked': true,
              'state': 'notifyOnly',
              'version': '0.7.4.3',
            },
          ),
        ),
      );
    });
    addTearDown(() async {
      await oldSubscription.cancel();
      await newSubscription.cancel();
      await oldSession.close();
      await newSession.close();
      await oldPair.host.close();
      await newPair.host.close();
    });
    await tester.pumpWidget(
      app(ServiceVersionNoticeSurface(session: oldSession)),
    );
    await tester.pumpAndSettle();
    expect(
      oldRequests.where((r) => r.name == 'applicationUpdates.autoState'),
      hasLength(1),
    );
    expect(find.textContaining('这个版本已停止服务'), findsNothing);
    await tester.pumpWidget(
      app(ServiceVersionNoticeSurface(session: newSession)),
    );
    await tester.pumpAndSettle();
    expect(
      newRequests.where((r) => r.name == 'applicationUpdates.autoState'),
      hasLength(1),
    );
    expect(find.textContaining('这个版本已停止服务'), findsOneWidget);
    final offer = ApplicationUpdateAvailability.forSession(newSession);
    expect(offer.value, '0.7.4.3');
    expect(ApplicationUpdateAvailability.forSession(oldSession).value, isNull);
    // Even a late old-session response must not clear the replacement state.
    final oldRequest = oldRequests.first;
    await oldPair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: oldRequest.name,
        correlationId: oldRequest.correlationId,
        sessionGeneration: 1,
        status: 'ok',
        payload: const {'schemaVersion': 1, 'currentVersionBlocked': false},
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('这个版本已停止服务'), findsOneWidget);
    expect(offer.value, '0.7.4.3');
    await newPair.host.send(
      const BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'applicationUpdates.autoChanged',
        sessionGeneration: 2,
        sequence: 1,
        payload: {
          'schemaVersion': 1,
          'currentVersionBlocked': true,
          'state': 'downloading',
          'version': '0.7.4.3',
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(offer.value, isNull);
    expect(newRequests, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
  for (final failPreparation in [false, true]) {
    testWidgets(
      'main notice uses manual check, prepare and guarded handoff (failure=$failPreparation)',
      (tester) async {
        final pair = InMemoryBridgeConnection.createPair();
        final session = BridgeClientSession(
          connection: pair.client,
          sessionGeneration: 1,
        );
        session.acceptHostCapabilities([
          'applicationUpdates.autoState',
          'applicationUpdates.autoChanged',
          'applicationUpdates.check',
          'applicationUpdates.prepare',
          'applicationUpdates.handoff',
        ]);
        final requests = <BridgeEnvelope>[];
        BridgeEnvelope response(
          BridgeEnvelope request,
          Map<String, Object?> payload, {
          String status = 'ok',
        }) => BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: 1,
          payload: payload,
          status: status,
        );
        final subscription = pair.host.incoming.listen((request) {
          requests.add(request);
          final Map<String, Object?> payload = switch (request.name) {
            'applicationUpdates.autoState' => {
              'schemaVersion': 1,
              'currentVersionBlocked': true,
            },
            'applicationUpdates.check' => {
              'schemaVersion': 1,
              'state': 'available',
              'currentVersion': '0.7.4.1',
              'availableVersion': '0.7.4.2',
              'notes': null,
            },
            'applicationUpdates.prepare' =>
              failPreparation
                  ? {'invalid': true}
                  : {
                      'schemaVersion': 1,
                      'version': '0.7.4.2',
                      'ticket': 'a' * 32,
                    },
            'applicationUpdates.handoff' => {
              'schemaVersion': 1,
              'accepted': true,
            },
            _ => {},
          };
          unawaited(pair.host.send(response(request, payload)));
        });
        addTearDown(() async {
          await subscription.cancel();
          await session.close();
          await pair.host.close();
        });
        ExitApplicationIntent? exit;
        await tester.pumpWidget(
          app(
            Actions(
              actions: {
                ExitApplicationIntent: CallbackAction<ExitApplicationIntent>(
                  onInvoke: (intent) {
                    exit = intent;
                    return null;
                  },
                ),
              },
              child: ServiceVersionNoticeSurface(session: session),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('立即更新'));
        await tester.pumpAndSettle();
        expect(
          requests
              .singleWhere((r) => r.name == 'applicationUpdates.check')
              .payload,
          {'schemaVersion': 1},
        );
        await tester.tap(find.text('更新并重启'));
        await tester.pumpAndSettle();
        expect(
          requests
              .singleWhere((r) => r.name == 'applicationUpdates.prepare')
              .payload['version'],
          '0.7.4.2',
        );
        if (failPreparation) {
          expect(find.textContaining('更新未准备完成'), findsOneWidget);
          final button = tester.widget<StarBridgeActionButton>(
            find.byKey(const Key('service-version-update')),
          );
          expect(button.onActivate, isNull);
          expect(find.textContaining('这个版本已停止服务'), findsOneWidget);
          expect(exit, isNull);
        } else {
          expect(exit, isNull);
          await tester.pump(UpdateInstallGuard.window);
          await tester.tap(find.text('重启并安装'));
          await tester.pumpAndSettle();
          expect(exit, isNotNull);
          expect(
            requests.where((r) => r.name == 'applicationUpdates.handoff'),
            isEmpty,
          );
          final handoff = exit!.beforeExit!();
          await tester.pumpAndSettle();
          expect(await handoff, isTrue);
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  }
}
