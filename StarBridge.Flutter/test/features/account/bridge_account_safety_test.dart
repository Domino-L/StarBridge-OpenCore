import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_safety.dart';
import 'package:starbridge_flutter/features/account/account_safety_dialog.dart';
import 'package:starbridge_flutter/features/account/bridge_account_safety.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/shared/diagnostics/loading_metrics.dart';

void main() {
  for (final state in ['signedIn', 'legacySignedIn']) {
    test(
      '$state uses the current account context with no alternate login',
      () async {
        final connection = _Connection()..state = state;
        final session =
            BridgeClientSession(connection: connection, sessionGeneration: 1)
              ..acceptHostCapabilities([
                'accountSafety.read',
                'accountSafety.appeal',
              ]);
        final port = BridgeAccountSafety(session);
        final snapshot = await port.read();
        expect(snapshot.restrictions, isEmpty);
        expect(connection.sent.map((e) => e.name), [
          'account.getCurrent',
          'accountSafety.read',
        ]);
        expect(connection.sent.last.accountContext, same(connection.owner));
        expect(
          await port.submit('sanction', 'reason', 'same-intent'),
          AccountAppealOutcome.submitted,
        );
        expect(connection.sent.last.payload, {
          'schemaVersion': 1,
          'sanctionId': 'sanction',
          'details': 'reason',
          'clientRequestId': 'same-intent',
        });
        port.dispose();
        await session.close();
      },
    );
  }
  test('signed out never sends a domain read or submission', () async {
    final connection = _Connection()..state = 'signedOut';
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 1,
    )..acceptHostCapabilities(['accountSafety.read', 'accountSafety.appeal']);
    final port = BridgeAccountSafety(session);
    await expectLater(
      port.read(),
      throwsA(
        isA<AccountSafetyException>().having(
          (e) => e.failure,
          'failure',
          AccountSafetyFailure.signedOut,
        ),
      ),
    );
    expect(
      await port.submit('sanction', 'reason', 'intent'),
      AccountAppealOutcome.sessionChanged,
    );
    expect(
      connection.sent.every((e) => e.name == 'account.getCurrent'),
      isTrue,
    );
    port.dispose();
    await session.close();
  });
  for (final scmOnly in [true, false]) {
    test(
      'relay identity refusal reads as ${scmOnly ? 'SCM-only' : 'signed out'}',
      () async {
        final connection = _Connection()
          ..safetyError = 'accountSafety.identity_unavailable';
        final session = BridgeClientSession(
          connection: connection,
          sessionGeneration: 1,
        )..acceptHostCapabilities(['accountSafety.read']);
        final port = BridgeAccountSafety(session, scmOnly: () => scmOnly);
        await expectLater(
          port.read(),
          throwsA(
            isA<AccountSafetyException>().having(
              (e) => e.failure,
              'failure',
              scmOnly
                  ? AccountSafetyFailure.scmOnly
                  : AccountSafetyFailure.signedOut,
            ),
          ),
        );
        port.dispose();
        await session.close();
      },
    );
  }
  test(
    'reauthorization stays signed out even for a SCM-only account',
    () async {
      final connection = _Connection()
        ..safetyError = 'account.reauthorization_required';
      final session = BridgeClientSession(
        connection: connection,
        sessionGeneration: 1,
      )..acceptHostCapabilities(['accountSafety.read']);
      final port = BridgeAccountSafety(session, scmOnly: () => true);
      await expectLater(
        port.read(),
        throwsA(
          isA<AccountSafetyException>().having(
            (e) => e.failure,
            'failure',
            AccountSafetyFailure.signedOut,
          ),
        ),
      );
      port.dispose();
      await session.close();
    },
  );
  test('malformed response is not empty success and uncertain submit is not repeated', () async {
    final connection = _Connection()..malformed = true;
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 1,
    )..acceptHostCapabilities(['accountSafety.read', 'accountSafety.appeal']);
    final port = BridgeAccountSafety(session);
    await expectLater(
      port.read(),
      throwsA(
        isA<AccountSafetyException>().having(
          (e) => e.failure,
          'failure',
          AccountSafetyFailure.invalid,
        ),
      ),
    );
    expect(
      await port.submit('sanction', 'reason', 'intent'),
      AccountAppealOutcome.unknown,
    );
    expect(
      connection.sent.where((e) => e.name == 'accountSafety.appeal'),
      hasLength(1),
    );
    port.dispose();
    await session.close();
  });

  testWidgets('row #8: an appeal submits after its account lookup moves', (
    tester,
  ) async {
    final connection = _Connection()..holdAccount = true;
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 1,
      requestTimeout: const Duration(minutes: 1),
    )..acceptHostCapabilities(['accountSafety.appeal']);
    final port = BridgeAccountSafety(session);
    addTearDown(() async {
      port.dispose();
      await session.close();
    });

    final stalled = session.beginRequest(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    final cancelled = expectLater(
      stalled.future,
      throwsA(isA<BridgeCancelledException>()),
    );
    await tester.pump(const Duration(seconds: 16));
    final appeal = port.submit('sanction', 'reason', 'intent');
    final first = connection.sent.single;

    await session.abandonAccountRead(stalled);
    await cancelled;
    connection.reply(first, cancelled: true);
    await tester.pump();
    expect(connection.sent.map((e) => e.name), [
      'account.getCurrent',
      'bridge.cancel',
      'account.getCurrent',
    ]);
    expect(
      connection.sent[1].payload['targetCorrelationId'],
      first.correlationId,
    );
    final replacement = connection.sent.last;
    expect(replacement.correlationId, isNot(first.correlationId));

    connection.reply(replacement);
    await tester.pump();
    expect(await appeal, AccountAppealOutcome.submitted);
    expect(connection.sent.map((e) => e.name), [
      'account.getCurrent',
      'bridge.cancel',
      'account.getCurrent',
      'accountSafety.appeal',
    ]);
    expect(connection.sent.last.accountContext, same(connection.owner));
    expect(connection.sent.last.payload['clientRequestId'], 'intent');
  });

  testWidgets('appeal lookup can time out after moving and still be retried', (
    tester,
  ) async {
    final connection = _Connection()
      ..sanctions = const [
        {
          'sanctionId': 'sanction',
          'type': 'warning',
          'summary': 'Test action',
          'issuedAt': '2026-09-13T12:00:00Z',
        },
      ];
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 1,
    )..acceptHostCapabilities(['accountSafety.read', 'accountSafety.appeal']);
    final controller = AccountSafetyController(
      BridgeAccountSafety(session),
      refreshInterval: const Duration(minutes: 1),
    );
    addTearDown(session.close);
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildStarBridgeTheme(
            StyleRegistry()
                .resolve(
                  AppPreferences.defaults.designStyleId,
                  AppearanceMode.dark,
                )
                .tokens,
            const Locale('en'),
          ),
          home: AccountSafetyDialog(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-safety-edit-sanction')));
      await tester.pumpAndSettle();
      final reason = find.byKey(const Key('account-safety-reason-sanction'));
      final submit = find.byKey(const Key('account-safety-submit-sanction'));
      const details = 'Please review this action.';
      await tester.enterText(reason, details);
      await tester.pump();

      connection.holdAccount = true;
      const lookupPayload = {'schemaVersion': 1};
      final stalled = session.beginRequest(
        'account.getCurrent',
        payload: lookupPayload,
      );
      final cancelled = expectLater(
        stalled.future,
        throwsA(isA<BridgeCancelledException>()),
      );
      // A longer-lived subscriber keeps the replacement alive for refresh.
      final observer = session.beginRequest(
        'account.getCurrent',
        payload: lookupPayload,
        timeout: const Duration(minutes: 1),
      );
      final first = connection.sent.last;
      await tester.tap(submit);
      await tester.pump(const Duration(seconds: 5));
      expect(connection.sent.last, same(first));

      await session.abandonAccountRead(stalled);
      await cancelled;
      await tester.pump();
      final replacement = connection.sent.last;
      expect(replacement.name, 'account.getCurrent');
      expect(replacement.correlationId, isNot(first.correlationId));
      await tester.pump(const Duration(seconds: 9));
      expect(controller.submitting, isTrue);
      await tester.pump(const Duration(seconds: 1));

      final appeals = connection.sent.where(
        (e) => e.name == 'accountSafety.appeal',
      );
      final timedOutOutcome = controller.appealOutcomes['sanction'];
      expect(appeals, isEmpty);
      expect(connection.sent.last, same(replacement));

      connection.holdAccount = false;
      connection.reply(replacement);
      await tester.pumpAndSettle();
      expect((await observer.future).correlationId, replacement.correlationId);
      expect(timedOutOutcome, AccountAppealOutcome.rejected);
      expect(controller.failure, isNull);
      expect(controller.busy, isFalse);
      expect(controller.canAppeal('sanction'), isTrue);
      expect(tester.widget<TextField>(reason).controller!.text, details);
      expect(
        find.text('Could not submit. Check the reason or try again later.'),
        findsOneWidget,
      );
      expect(submit, findsOneWidget);
      expect(appeals, isEmpty);

      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(appeals.single.payload['details'], details);
      expect(
        controller.appealOutcomes['sanction'],
        AccountAppealOutcome.submitted,
      );
      expect(find.text('Appeal submitted'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    }
  });

  testWidgets('post-dispatch diagnostics cannot reject an in-flight appeal', (
    tester,
  ) async {
    final connection = _Connection()
      ..holdAppeal = true
      ..sanctions = const [
        {
          'sanctionId': 'sanction',
          'type': 'warning',
          'summary': 'Test action',
          'issuedAt': '2026-09-13T12:00:00Z',
        },
      ];
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 1,
    )..acceptHostCapabilities(['accountSafety.read', 'accountSafety.appeal']);
    final controller = AccountSafetyController(BridgeAccountSafety(session));
    addTearDown(session.close);
    try {
      await tester.pump();
      expect(controller.canAppeal('sanction'), isTrue);
      final appeals = connection.sent.where(
        (e) => e.name == 'accountSafety.appeal',
      );
      var observerThrew = false;
      final metrics = LoadingMetrics(
        nowUs: () {
          if (appeals.isNotEmpty && !observerThrew) {
            observerThrew = true;
            throw StateError('Synthetic post-dispatch diagnostics failure');
          }
          return 0;
        },
        write: (_) {},
      );

      final submission = runZoned(
        () => controller.submit(
          'sanction',
          'reason',
          controller.identityRevision,
        ),
        zoneValues: {loadingMetricsZoneKey: metrics},
      );
      await tester.pump();
      expect(observerThrew, isTrue);
      final appeal = appeals.single;
      expect(controller.submitting, isTrue);
      expect(controller.appealOutcomes['sanction'], isNull);
      await controller.submit(
        'sanction',
        'reason',
        controller.identityRevision,
      );
      expect(appeals, [appeal]);

      connection.reply(appeal);
      await tester.pump();
      await submission;
      expect(controller.submitting, isFalse);
      expect(
        controller.appealOutcomes['sanction'],
        AccountAppealOutcome.submitted,
      );
      expect(appeals, [appeal]);
    } finally {
      controller.dispose();
    }
  });

  for (final timedOut in [false, true]) {
    testWidgets(
      'row #9: ${timedOut ? 'timeout' : 'cancellation'} after appeal send stays unknown',
      (tester) async {
        final connection = _Connection()..holdAppeal = true;
        final session = BridgeClientSession(
          connection: connection,
          sessionGeneration: 1,
        )..acceptHostCapabilities(['accountSafety.appeal']);
        final port = BridgeAccountSafety(session);
        addTearDown(() async {
          port.dispose();
          await session.close();
        });

        AccountAppealOutcome? outcome;
        final appeal = port
            .submit('sanction', 'reason', 'intent')
            .then((result) => outcome = result);
        await tester.pump();
        expect(connection.sent.map((e) => e.name), [
          'account.getCurrent',
          'accountSafety.appeal',
        ]);
        final write = connection.sent.last;
        if (timedOut) {
          await tester.pump(const Duration(seconds: 29));
          expect(outcome, isNull);
          await tester.pump(const Duration(seconds: 1));
        } else {
          connection.reply(write, cancelled: true);
          await tester.pump();
        }
        expect(await appeal, AccountAppealOutcome.unknown);
        expect(connection.sent.where((e) => e.name == write.name), [write]);
      },
    );
  }
}

class _Connection implements BridgeConnection {
  final stream = StreamController<BridgeEnvelope>();
  final sent = <BridgeEnvelope>[];
  String state = 'signedIn';
  bool malformed = false;
  bool holdAccount = false;
  bool holdAppeal = false;
  String? safetyError;
  List<Map<String, Object?>> sanctions = const [];
  final owner = const BridgeAccountContext(
    environment: 'test',
    authority: 'starbridge-relay-test',
    subject: 'synthetic',
  );
  @override
  Stream<BridgeEnvelope> get incoming => stream.stream;
  @override
  Future<void> send(BridgeEnvelope request) async {
    sent.add(request);
    if (request.name == 'bridge.cancel' ||
        (request.name == 'account.getCurrent' && holdAccount) ||
        (request.name == 'accountSafety.appeal' && holdAppeal)) {
      return;
    }
    reply(request);
  }

  void reply(BridgeEnvelope request, {bool cancelled = false}) {
    if (cancelled) {
      stream.add(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          payload: const {},
          status: 'cancelled',
          error: const BridgeErrorBody(
            code: 'bridge.cancelled',
            message: 'Synthetic cancellation.',
            retryable: false,
          ),
        ),
      );
      return;
    }
    final account = request.name == 'account.getCurrent';
    if (!account && safetyError != null) {
      stream.add(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          payload: const {},
          status: 'error',
          error: BridgeErrorBody(
            code: safetyError!,
            message: 'Synthetic refusal.',
            retryable: false,
          ),
        ),
      );
      return;
    }
    stream.add(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: state == 'signedOut' ? null : owner,
        status: 'ok',
        payload: account
            ? {'schemaVersion': 1, 'state': state}
            : malformed
            ? {}
            : request.name == 'accountSafety.appeal'
            ? {'schemaVersion': 1, 'outcome': 'submitted'}
            : {
                'schemaVersion': 1,
                'sanctions': sanctions,
                'appeals': [],
                'restrictions': [],
                'updatedAt': '2026-09-13T12:00:00Z',
              },
      ),
    );
  }

  @override
  Future<void> close() => stream.close();
}
