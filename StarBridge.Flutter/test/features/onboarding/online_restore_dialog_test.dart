import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_online_review_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/online_installation_port.dart';
import 'package:starbridge_flutter/features/onboarding/online_restore_dialog.dart';
import 'package:starbridge_flutter/features/onboarding/online_review_failure.dart';
import 'package:starbridge_flutter/features/onboarding/online_review_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../app/tray_quick_panel_test.dart' show app;
import 'online_review_test_support.dart';
import 'retained_online_review_test.dart' show retainedWire;

OnlineInstallationSnapshot receipt(String state, {bool running = false}) =>
    OnlineInstallationSnapshot(
      revision: 3,
      phase: running
          ? OnlineInstallationPhase.running
          : OnlineInstallationPhase.completed,
      controlGeneration: 8,
      modeRevision: 4,
      modeState: state,
    );

class InstallationPort implements OnlineInstallationPort {
  @override
  bool supported = true;
  final revisions = <int>[], readRevisions = <int>[];
  final pending = Completer<OnlineInstallationSnapshot>();
  OnlineInstallationSnapshot observation = receipt('online');
  @override
  Future<OnlineInstallationSnapshot> install(int revision) {
    revisions.add(revision);
    return pending.future;
  }

  @override
  Future<OnlineInstallationSnapshot> read(int revision) async {
    readRevisions.add(revision);
    return observation;
  }
}

void main() {
  Future<Future<bool> Function()> open(
    WidgetTester tester,
    OnlineReviewPort review,
    InstallationPort port,
    Future<bool> Function() installed,
  ) async {
    Future<bool>? completed;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () {
              completed = showOnlineRestoreDialog(
                context,
                review: review,
                installation: port,
                onInstalled: installed,
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return () => completed!;
  }

  FakeOnlinePort confirmed() =>
      FakeOnlinePort()
        ..snapshot = OnlineReviewWire.parse(reviewWire(confirmed: true));

  testWidgets('error retry realigns the pipe before reading the review', (
    tester,
  ) async {
    final f = OnlineBridgeFixture(
      retainedProtocol: true,
      installationPhase: 'idle',
    );
    addTearDown(f.close);
    const read = 'onboarding.onlineReview.v2.read';
    f.onRequest = (request) {
      if (request.name == 'host.hello') {
        expectSync(request.sessionGeneration, 7);
        return f.respond(
          request,
          value: {
            'selectedProtocol': BridgeProtocol.currentVersion,
            'sessionGeneration': 9,
            'hostInstanceId': 'synthetic-host',
            'maximumFrameBytes': BridgeProtocol.maximumFrameBytes,
            'hostCapabilities': [
              'host.lifecycle',
              'account.read',
              'account.lifecycle',
              'officialFleet.read',
              'applicationPreferences.read',
              'applicationPreferences.write',
              BridgeOnlineReviewAdapter.retainedCapability,
            ],
          },
        );
      }
      expectSync(request.name, read);
      if (request.sessionGeneration == 9) {
        return f.respond(request, value: retainedWire());
      }
      return f.respond(
        request,
        status: 'error',
        errorCode: 'firstUse.context_changed',
      );
    };
    await open(tester, f.adapter, InstallationPort(), () async => true);
    final code = find.textContaining('host:firstUse.context_changed');
    expect(code, findsOneWidget);
    await tester.tap(find.byKey(const Key('online-review-refresh')));
    await tester.pumpAndSettle();
    expect(f.requests.map((request) => request.name), [
      read,
      'host.hello',
      read,
    ]);
    expect(f.requests.last.sessionGeneration, 9);
    expect(code, findsNothing);
    expect(find.byKey(const Key('online-restore-cancel-switch')), findsNothing);
  });

  for (final scenario in [
    (
      name: 'cancel switch uses the fresh review revision',
      close: false,
      closeWhileCancelling: false,
      fallback: false,
      fails: false,
    ),
    (
      name: 'close uses the fresh mode revision when the review cannot be read',
      close: true,
      closeWhileCancelling: false,
      fallback: true,
      fails: false,
    ),
    (
      name: 'close still dismisses when the cancel fails',
      close: true,
      closeWhileCancelling: false,
      fallback: false,
      fails: true,
    ),
    (
      name: 'close during cancel switch dismisses before its timeout',
      close: false,
      closeWhileCancelling: true,
      fallback: false,
      fails: false,
    ),
  ]) {
    testWidgets(scenario.name, (tester) async {
      final f = OnlineBridgeFixture(
        retainedProtocol: true,
        installationPhase: 'idle',
      );
      addTearDown(f.close);
      const read = 'onboarding.onlineReview.v2.read';
      const mode = 'onboarding.mode.read';
      const cancel = 'onboarding.onlineReview.v2.cancel';
      var reads = 0;
      final cancelling = Completer<BridgeEnvelope>();
      f.onRequest = (request) async {
        // A timed-out request is followed by the session's own bridge.cancel.
        if (request.messageType != 'request' ||
            request.name == 'bridge.cancel') {
          return;
        }
        switch (request.name) {
          case read:
            if (++reads == 1 || scenario.fallback) {
              await f.respond(
                request,
                status: 'error',
                errorCode: 'firstUse.online_review_failed',
              );
            } else {
              await f.respond(
                request,
                value: {...retainedWire(), 'revision': 11},
              );
            }
          case mode:
            await f.respond(
              request,
              value: {
                'schemaVersion': 1,
                'revision': 14,
                'state': 'signInRequired',
              },
            );
          case cancel:
            cancelling.complete(request);
          default:
            fail('Unexpected bridge request');
        }
      };
      final done = await open(
        tester,
        f.adapter,
        InstallationPort(),
        () async => true,
      );
      await tester.tap(
        find.byKey(
          Key(
            scenario.close
                ? 'online-restore-close'
                : 'online-restore-cancel-switch',
          ),
        ),
      );
      await tester.pump();
      final request = await cancelling.future;
      expect(request.payload, {
        'schemaVersion': 2,
        'revision': scenario.fallback ? 14 : 11,
      });
      expect(f.requests.map((request) => request.name), [
        read,
        read,
        if (scenario.fallback) mode,
        cancel,
      ]);
      if (scenario.closeWhileCancelling) {
        await tester.tap(find.byKey(const Key('online-restore-close')));
      }
      final closes = scenario.close || scenario.closeWhileCancelling;
      if (closes) {
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(await done(), false);
      } else {
        expect(find.byType(AlertDialog), findsOneWidget);
      }
      if (scenario.closeWhileCancelling) {
        await tester.pump(const Duration(seconds: 20));
        expect(tester.takeException(), isNull);
        expect(
          f.requests.where((request) => request.name == cancel),
          hasLength(1),
        );
        return;
      }
      if (scenario.fails) {
        await f.respond(
          request,
          status: 'error',
          errorCode: 'firstUse.operation_in_progress',
        );
      } else {
        await f.respond(
          request,
          value: {
            ...onlineWire(mode: 'local', state: 'notStarted', revision: 15),
            'schemaVersion': 2,
            'retainsSession': false,
          },
        );
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (!closes) {
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.byKey(const Key('online-restore-cancel-switch')),
          findsNothing,
        );
      }
    });
  }

  testWidgets('close during an error retry still attempts recovery cancel', (
    tester,
  ) async {
    final f = OnlineBridgeFixture(
      retainedProtocol: true,
      installationPhase: 'idle',
    );
    addTearDown(f.close);
    const read = 'onboarding.onlineReview.v2.read';
    const cancel = 'onboarding.onlineReview.v2.cancel';
    final hello = Completer<BridgeEnvelope>();
    var reads = 0;
    f.onRequest = (request) async {
      switch (request.name) {
        case 'host.hello':
          hello.complete(request);
        case read:
          if (++reads == 1) {
            await f.respond(
              request,
              status: 'error',
              errorCode: 'firstUse.online_review_failed',
            );
          } else {
            await f.respond(request, value: retainedWire());
          }
        case cancel:
          await f.respond(
            request,
            value: {
              ...onlineWire(mode: 'local', state: 'notStarted', revision: 8),
              'schemaVersion': 2,
              'retainsSession': false,
            },
          );
        default:
          fail('Unexpected bridge request');
      }
    };
    final done = await open(
      tester,
      f.adapter,
      InstallationPort(),
      () async => true,
    );
    await tester.tap(find.byKey(const Key('online-review-refresh')));
    await tester.pump();
    expect(hello.isCompleted, isTrue);
    await tester.tap(find.byKey(const Key('online-restore-close')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(await done(), false);
    expect(f.requests.map((request) => request.name), [
      read,
      'host.hello',
      read,
      cancel,
    ]);
    await f.respond(
      await hello.future,
      status: 'error',
      errorCode: 'firstUse.context_changed',
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  for (final state in [
    'operationInProgress',
    'authorizing',
    'recoveryRequired',
  ]) {
    testWidgets('cancel pending skips a write for $state', (tester) async {
      final f = OnlineBridgeFixture(
        retainedProtocol: true,
        installationPhase: 'idle',
      );
      addTearDown(f.close);
      const read = 'onboarding.onlineReview.v2.read';
      const mode = 'onboarding.mode.read';
      final fallback = state == 'recoveryRequired';
      var reads = 0;
      f.onRequest = (request) {
        if (request.name == read) {
          if (++reads == 1 || fallback) {
            return f.respond(
              request,
              status: 'error',
              errorCode: 'firstUse.online_review_failed',
            );
          }
          return f.respond(request, value: retainedWire(state: state));
        }
        expectSync(request.name, mode);
        return f.respond(
          request,
          value: {'schemaVersion': 1, 'revision': 14, 'state': state},
        );
      };
      await open(tester, f.adapter, InstallationPort(), () async => true);
      await tester.tap(find.byKey(const Key('online-restore-cancel-switch')));
      await tester.pumpAndSettle();
      expect(f.requests.map((request) => request.name), [
        read,
        read,
        if (fallback) mode,
      ]);
      expect(
        find.textContaining('host:firstUse.online_review_failed'),
        fallback ? findsOneWidget : findsNothing,
      );
    });
  }

  const hello = 'host.hello';
  const reviewRead = 'onboarding.onlineReview.v2.read';
  const modeRead = 'onboarding.mode.read';
  const reviewCancel = 'onboarding.onlineReview.v2.cancel';
  for (final (realign, pending) in [
    (true, hello),
    (true, reviewRead),
    (false, reviewRead),
    (false, modeRead),
    (false, reviewCancel),
  ]) {
    testWidgets(
      '${realign ? 'realign' : 'cancel pending'}: $pending waits 20 seconds',
      (tester) async {
        final f = OnlineBridgeFixture(
          retainedProtocol: true,
          installationPhase: 'idle',
        );
        addTearDown(f.close);
        f.onRequest = (request) async {
          // A timed-out request is followed by the session's own bridge.cancel.
          if (request.messageType != 'request' ||
              request.name == pending ||
              request.name == 'bridge.cancel') {
            return;
          }
          switch (request.name) {
            case hello:
              await f.respond(
                request,
                value: {
                  'selectedProtocol': BridgeProtocol.currentVersion,
                  'sessionGeneration': 7,
                  'hostInstanceId': 'synthetic-host',
                  'maximumFrameBytes': BridgeProtocol.maximumFrameBytes,
                  'hostCapabilities': [
                    'host.lifecycle',
                    'account.read',
                    'account.lifecycle',
                    'officialFleet.read',
                    'applicationPreferences.read',
                    'applicationPreferences.write',
                    BridgeOnlineReviewAdapter.retainedCapability,
                  ],
                },
              );
            case reviewRead:
              if (pending == modeRead) {
                await f.respond(
                  request,
                  status: 'error',
                  errorCode: 'firstUse.online_review_failed',
                );
              } else {
                await f.respond(request, value: retainedWire());
              }
            case modeRead:
              await f.respond(
                request,
                value: {
                  'schemaVersion': 1,
                  'revision': 14,
                  'state': 'recoveryRequired',
                },
              );
            default:
              fail('Unexpected recovery request');
          }
        };
        final request = realign
            ? f.adapter.realignAndRead()
            : f.adapter.cancelPending();
        Object? outcome;
        unawaited(
          request.then<void>(
            (value) => outcome = value,
            onError: (Object error) => outcome = error,
          ),
        );
        await tester.pump();
        expect(f.requests.last.name, pending);
        await tester.pump(const Duration(seconds: 19, milliseconds: 999));
        expect(outcome, isNull);
        expect(f.requests.last.name, pending);
        await tester.pump(const Duration(milliseconds: 1));
        if (!realign && pending == reviewRead) {
          // A read timeout falls back to a mode read instead of escaping.
          expect(
            f.requests
                .lastWhere((request) => request.messageType == 'request')
                .name,
            modeRead,
          );
          expect(outcome, isA<OnlineReviewSnapshot>());
        } else {
          expect(
            outcome,
            isA<OnlineReviewFailure>().having(
              (failure) => failure.code,
              'code',
              'transport:timeout',
            ),
          );
        }
      },
    );
  }

  testWidgets(
    'failed restore keeps local result without showing diagnostic codes',
    (tester) async {
      final review = confirmed(), port = InstallationPort();
      var refreshes = 0;
      await open(tester, review, port, () async {
        refreshes++;
        return true;
      });
      await tester.tap(find.byKey(const Key('online-restore-install')));
      port.pending.complete(
        const OnlineInstallationSnapshot(
          revision: 3,
          phase: OnlineInstallationPhase.completed,
          controlGeneration: 8,
          modeRevision: 4,
          modeState: 'offline',
          failure: OnlineInstallationFailure('configureBusiness', 'storage'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('尚未确认恢复结果。请重新检查；不会重复执行恢复。'), findsOneWidget);
      expect(find.byKey(const Key('online-restore-diagnostic')), findsNothing);
      expect(find.textContaining('configureBusiness/storage'), findsNothing);
      expect(refreshes, 0);
      expect(port.revisions, [3]);
      await tester.pumpWidget(const SizedBox());
      await review.close();
    },
  );

  testWidgets(
    'direct restore observes its original installation without replay',
    (tester) async {
      final review = FakeOnlinePort(), port = InstallationPort();
      Future<bool>? done;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () {
                done = showOnlineRestoreDialog(
                  context,
                  review: review,
                  installation: port,
                  onInstalled: () async => true,
                  installationRevision: 3,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(await done!, true);
      expect(port.readRevisions, [3]);
      expect(port.revisions, isEmpty);
      expect(review.actions, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await review.close();
    },
  );

  testWidgets('a retained account confirmed here can be installed', (
    tester,
  ) async {
    final review = FakeOnlinePort()
      ..snapshot = OnlineReviewWire.parse(
        retainedWire(state: 'accountConfirmedForHandoff'),
        retainedProtocol: true,
      );
    await open(tester, review, InstallationPort(), () async => true);
    expect(find.byKey(const Key('online-restore-install')), findsOneWidget);
    await tester.tap(find.byKey(const Key('online-restore-close')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await review.close();
  });

  testWidgets('an unverified retained account has nothing to install', (
    tester,
  ) async {
    final review = FakeOnlinePort()
      ..snapshot = OnlineReviewWire.parse(
        retainedWire(state: 'verificationRequired'),
        retainedProtocol: true,
      );
    await open(tester, review, InstallationPort(), () async => true);
    expect(find.byKey(const Key('online-restore-install')), findsNothing);
    await tester.tap(find.byKey(const Key('online-restore-close')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await review.close();
  });

  testWidgets('opening and identity confirmation never install automatically', (
    tester,
  ) async {
    final review = FakeOnlinePort()
      ..snapshot = OnlineReviewWire.parse(reviewWire());
    final port = InstallationPort();
    var refreshed = 0;
    await open(tester, review, port, () async {
      refreshed++;
      return true;
    });
    expect(port.revisions, isEmpty);
    expect(find.byKey(const Key('online-restore-install')), findsNothing);
    await tester.tap(find.byKey(const Key('online-review-confirm')));
    await tester.pumpAndSettle();
    expect(review.actions, [OnlineReviewAction.confirm]);
    expect(port.revisions, isEmpty);
    await tester.tap(find.byKey(const Key('online-restore-install')));
    await tester.pumpAndSettle();
    expect(port.revisions, [3]);
    expect(refreshed, 0);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const Key('online-restore-recheck')))
          .onPressed,
      isNull,
    );
    port.pending.complete(receipt('online'));
    await tester.pumpAndSettle();
    expect(refreshed, 1);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await review.close();
  });

  testWidgets(
    'unknown outcome rechecks read-only and waits for fresh account confirmation',
    (tester) async {
      final review = confirmed(), port = InstallationPort();
      var refreshed = 0, accept = false;
      final done = await open(tester, review, port, () async {
        refreshed++;
        return accept;
      });
      await tester.tap(find.byKey(const Key('online-restore-install')));
      port.pending.completeError(TimeoutException('Observer wait expired'));
      await tester.pumpAndSettle();
      expect(find.textContaining('尚未确认恢复结果'), findsOneWidget);
      await tester.tap(find.byKey(const Key('online-restore-recheck')));
      await tester.pumpAndSettle();
      expect(port.revisions, [3]);
      expect(port.readRevisions, [3]);
      expect(refreshed, 1);
      expect(find.byType(AlertDialog), findsOneWidget);
      accept = true;
      await tester.tap(find.byKey(const Key('online-restore-recheck')));
      await tester.pumpAndSettle();
      expect(await done(), true);
      expect(port.revisions, [3]);
      expect(port.readRevisions, [3, 3]);
      await tester.pumpWidget(const SizedBox());
      await review.close();
    },
  );

  for (final state in [
    'local',
    'offline',
    'recoveryRequired',
    'signInRequired',
  ]) {
    testWidgets(
      'completed $state does not announce online or replay installation',
      (tester) async {
        final review = confirmed(), port = InstallationPort();
        var refreshed = 0;
        await open(tester, review, port, () async {
          refreshed++;
          return true;
        });
        await tester.tap(find.byKey(const Key('online-restore-install')));
        port.pending.complete(receipt(state));
        port.observation = receipt(state);
        await tester.pumpAndSettle();
        expect(find.text('尚未确认恢复结果。请重新检查；不会重复执行恢复。'), findsOneWidget);
        expect(refreshed, 0);
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.byKey(const Key('online-restore-recheck')));
        await tester.pumpAndSettle();
        expect(refreshed, 0);
        expect(port.revisions, [3]);
        expect(port.readRevisions, [3]);
        await tester.tap(find.byKey(const Key('online-restore-close')));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
        await review.close();
      },
    );
  }
  testWidgets('running physical task is polled, never installed twice', (
    tester,
  ) async {
    final review = confirmed(), port = InstallationPort();
    var refreshed = 0;
    await open(tester, review, port, () async {
      refreshed++;
      return true;
    });
    await tester.tap(find.byKey(const Key('online-restore-install')));
    port.pending.complete(receipt('switching', running: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(port.revisions, [3]);
    expect(port.readRevisions, [3]);
    expect(refreshed, 1);
    await tester.pumpWidget(const SizedBox());
    await review.close();
  });
  testWidgets('closing reviewed identity cancels review without installing', (
    tester,
  ) async {
    final review = FakeOnlinePort()
      ..snapshot = OnlineReviewWire.parse(reviewWire());
    final port = InstallationPort();
    final done = await open(tester, review, port, () async => true);
    await tester.tap(find.byKey(const Key('online-restore-close')));
    await tester.pumpAndSettle();
    expect(review.actions, [OnlineReviewAction.cancel]);
    expect(port.revisions, isEmpty);
    expect(await done(), false);
    await tester.pumpWidget(const SizedBox());
    await review.close();
  });
}
