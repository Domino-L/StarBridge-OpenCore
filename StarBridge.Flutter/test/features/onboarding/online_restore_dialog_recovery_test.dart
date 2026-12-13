import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/onboarding/online_installation_port.dart';
import 'package:starbridge_flutter/features/onboarding/online_restore_dialog.dart';
import 'package:starbridge_flutter/features/onboarding/online_review_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../app/tray_quick_panel_test.dart' show app;
import 'online_review_test_support.dart';
import 'retained_online_review_test.dart' show retainedWire;

class _UnusedInstallation implements OnlineInstallationPort {
  @override
  bool get supported => true;
  @override
  Future<OnlineInstallationSnapshot> install(int revision) =>
      throw StateError('The restore dialog must not install here.');
  @override
  Future<OnlineInstallationSnapshot> read(int revision) =>
      throw StateError('The restore dialog must not observe here.');
}

const _read = 'onboarding.onlineReview.v2.read';
const _mode = 'onboarding.mode.read';
const _cancel = 'onboarding.onlineReview.v2.cancel';

void main() {
  Future<void> open(WidgetTester tester, OnlineReviewPort review) async {
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              showOnlineRestoreDialog(
                context,
                review: review,
                installation: _UnusedInstallation(),
                onInstalled: () async => true,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> failRead(OnlineBridgeFixture f, BridgeEnvelope request) =>
      f.respond(
        request,
        status: 'error',
        errorCode: 'firstUse.online_review_failed',
      );

  for (final fallback in [false, true]) {
    testWidgets('recovery cancel leaves a running installation alone '
        '(${fallback ? 'mode fallback' : 'fresh review'})', (tester) async {
      final f = OnlineBridgeFixture(
        retainedProtocol: true,
        installationPhase: 'running',
      );
      addTearDown(f.close);
      var reads = 0;
      f.onRequest = (request) {
        if (request.messageType != 'request') return Future.value();
        if (request.name == _read) {
          return ++reads == 1 || fallback
              ? failRead(f, request)
              : f.respond(request, value: retainedWire(revision: 11));
        }
        expectSync(request.name, _mode);
        return f.respond(
          request,
          value: {
            'schemaVersion': 1,
            'revision': 14,
            'state': 'signInRequired',
          },
        );
      };
      await open(tester, f.adapter);
      await tester.tap(find.byKey(const Key('online-restore-cancel-switch')));
      await tester.pumpAndSettle();
      expect(f.installationReads, 1);
      expect(f.requests.map((request) => request.name), [
        _read,
        _read,
        if (fallback) _mode,
      ]);
      expect(f.requests.where((request) => request.name == _cancel), isEmpty);
      // Closing afterwards must not cancel the running installation either.
      await tester.tap(find.byKey(const Key('online-restore-close')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(f.requests.where((request) => request.name == _cancel), isEmpty);
    });
  }

  testWidgets('close after an operationInProgress review does not cancel', (
    tester,
  ) async {
    final f = OnlineBridgeFixture(
      retainedProtocol: true,
      installationPhase: 'idle',
    );
    addTearDown(f.close);
    var reads = 0;
    f.onRequest = (request) {
      if (request.messageType != 'request') return Future.value();
      expectSync(request.name, _read);
      return ++reads == 1
          ? failRead(f, request)
          : f.respond(
              request,
              value: retainedWire(state: 'operationInProgress', revision: 11),
            );
    };
    await open(tester, f.adapter);
    await tester.tap(find.byKey(const Key('online-restore-cancel-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('online-restore-close')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(f.requests.map((request) => request.name), [_read, _read]);
    expect(f.installationReads, 0);
  });

  testWidgets('an invalidation during a recovery request keeps close usable', (
    tester,
  ) async {
    final f = OnlineBridgeFixture(
      retainedProtocol: true,
      installationPhase: 'idle',
    );
    addTearDown(f.close);
    var reads = 0;
    final pending = Completer<BridgeEnvelope>();
    f.onRequest = (request) {
      if (request.messageType != 'request' || request.name == 'bridge.cancel') {
        return Future.value();
      }
      expectSync(request.name, _read);
      if (++reads == 1) return failRead(f, request);
      pending.complete(request);
      return Future.value();
    };
    await open(tester, f.adapter);
    await tester.tap(find.byKey(const Key('online-restore-cancel-switch')));
    await tester.pump();
    await pending.future;
    await f.pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        sequence: 1,
        name: 'account.changed',
        correlationId: 'synthetic-event',
        sessionGeneration: 7,
        status: 'ok',
        payload: const {},
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('online-restore-close')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pump(const Duration(seconds: 20));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the refresh after an invalidation keeps close usable', (
    tester,
  ) async {
    final f = OnlineBridgeFixture(
      retainedProtocol: true,
      installationPhase: 'idle',
    );
    addTearDown(f.close);
    var reads = 0;
    final pending = Completer<BridgeEnvelope>();
    final followUp = Completer<BridgeEnvelope>();
    f.onRequest = (request) {
      if (request.messageType != 'request' || request.name == 'bridge.cancel') {
        return Future.value();
      }
      if (request.name == _mode) {
        return f.respond(
          request,
          value: {'schemaVersion': 1, 'revision': 14, 'state': 'local'},
        );
      }
      expectSync(request.name, _read);
      switch (++reads) {
        case 1:
          return failRead(f, request);
        case 2:
          pending.complete(request);
        default:
          if (!followUp.isCompleted) followUp.complete(request);
      }
      return Future.value();
    };
    await open(tester, f.adapter);
    await tester.tap(find.byKey(const Key('online-restore-cancel-switch')));
    await tester.pump();
    final first = await pending.future;
    await f.pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        sequence: 1,
        name: 'account.changed',
        correlationId: 'synthetic-event',
        sessionGeneration: 7,
        status: 'ok',
        payload: const {},
      ),
    );
    await tester.pump();
    // The superseded request ends; the controller starts its follow-up read.
    await f.respond(first, value: retainedWire(revision: 11));
    await tester.pump();
    await followUp.future;
    await tester.pump();
    await tester.tap(find.byKey(const Key('online-restore-close')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pump(const Duration(minutes: 5));
    expect(tester.takeException(), isNull);
  });
}
