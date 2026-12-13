import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_balance_source.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_client.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/daily_sign_bridge_models.dart';

import '../daily_sign/daily_sign_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final timeout in [false, true]) {
    test(
      'account-only balance hides after ${timeout ? 'timeout' : 'bridge error'}',
      () async {
        var failRead = false;
        final pendingAccount = Completer<Map<String, Object?>>();
        final host = DailySignTestHost(
          (_) => fail('A signed-out account must not request a balance'),
          handleAccount: (_) => failRead && timeout
              ? pendingAccount.future
              : {'schemaVersion': 1, 'state': 'signedOut'},
          bridgeError: (_) => failRead && !timeout
              ? const BridgeErrorBody(
                  code: 'account.unavailable',
                  message: 'Account read failed',
                  retryable: true,
                )
              : null,
        );
        addTearDown(host.close);
        host.session.acceptHostCapabilities(['account.read']);
        final source = BridgePointsBalanceSource(
          BridgePointsClient(host.session),
        );
        addTearDown(source.dispose);
        await source.refresh();
        expect(source.state.value, isA<PointsBalanceSignedOut>());

        failRead = true;
        await source.refresh();
        if (timeout) {
          pendingAccount.complete({'schemaVersion': 1, 'state': 'signedOut'});
        }
        expect(source.state.value, isA<PointsBalanceHidden>());
      },
    );
  }

  test('account-only signed-out host keeps a distinct balance state', () async {
    final host = DailySignTestHost(
      (_) => fail('A signed-out account must not request a balance'),
      handleAccount: (_) => {'schemaVersion': 1, 'state': 'signedOut'},
    );
    addTearDown(host.close);
    host.session.acceptHostCapabilities(['account.read']);
    final client = BridgePointsClient(host.session);
    expect(await client.readSummary(), isA<PointsNotLive>());
    final source = BridgePointsBalanceSource(client);
    addTearDown(source.dispose);
    await source.refresh();

    expect(source.state.value, isA<PointsBalanceSignedOut>());
  });

  test('not-live summary still hides the balance', () async {
    final host = DailySignTestHost(
      (_) => {'schemaVersion': 1, 'state': 'notLive'},
    );
    addTearDown(host.close);
    host.session.acceptHostCapabilities([
      BridgePointsClient.readSummaryCapability,
    ]);
    final client = BridgePointsClient(host.session);
    expect(await client.readSummary(), isA<PointsNotLive>());
    final source = BridgePointsBalanceSource(client);
    addTearDown(source.dispose);
    await source.refresh();

    expect(source.state.value, isA<PointsBalanceHidden>());
  });

  test('signed-out balance becomes known after sign-in', () async {
    var signedIn = false;
    final host = DailySignTestHost(
      (_) => {'schemaVersion': 1, 'balance': 800},
      handleAccount: (_) => {
        'schemaVersion': 1,
        'state': signedIn ? 'signedIn' : 'signedOut',
      },
    );
    addTearDown(host.close);
    host.session.acceptHostCapabilities(['account.read']);
    final source = BridgePointsBalanceSource(BridgePointsClient(host.session));
    addTearDown(source.dispose);
    await source.refresh();
    expect(source.state.value, isA<PointsBalanceSignedOut>());

    signedIn = true;
    host.session.acceptHostCapabilities([
      'account.read',
      BridgePointsClient.readSummaryCapability,
    ]);
    await Future<void>.delayed(Duration.zero);
    await source.refresh();
    expect(source.state.value, const PointsBalanceKnown(800));
  });

  test(
    'redemption returns a successful result scoped to the original request',
    () async {
      final host = DailySignTestHost((request) {
        expect(request.name, 'points.redeem');
        return {
          'schemaVersion': 1,
          'redemptionId': 15,
          'itemId': 'visor.verdict-v2',
          'price': 1200,
          'balance': 17550,
        };
      });
      addTearDown(host.close);
      host.session.acceptHostCapabilities(['points.redeem']);

      final result = await BridgePointsClient(host.session).redeem(
        requestId: '3F0C539A-DC23-4CAC-8F07-9226A4AC7A55',
        itemId: 'visor.verdict-v2',
        expectedPrice: 1200,
      ) as PointsSuccess;

      expect(result.fields['redemptionId'], 15);
      expect(result.fields['balance'], 17550);
      expect(result.owner.toJson(), host.seen.last.accountContext!.toJson());
      expect(result.generation, host.seen.last.sessionGeneration);
    },
  );

  test(
    'only the exact versioned notLive reply is treated as not live',
    () async {
      var reply = <String, Object?>{'schemaVersion': 1, 'state': 'notLive'};
      final host = DailySignTestHost((_) => reply);
      addTearDown(host.close);
      host.session.acceptHostCapabilities(['points.syncScm']);
      final client = BridgePointsClient(host.session);

      expect(await client.syncScm(), isA<PointsNotLive>());
      reply = {...reply, 'balance': 17550, 'cached': false, 'granted': []};
      expect(await client.syncScm(), isA<PointsSuccess>());
      reply = {...reply, 'state': 'ok'};
      expect(await client.syncScm(), isA<PointsSuccess>());
    },
  );

  test('stale balance updates leave a pending summary active', () async {
    final entered = Completer<BridgeEnvelope>();
    final summary = Completer<Map<String, Object?>>();
    final host = DailySignTestHost((request) {
      expect(request.name, BridgePointsClient.readSummaryCapability);
      entered.complete(request);
      return summary.future;
    });
    addTearDown(host.close);
    host.session.acceptHostCapabilities([
      BridgePointsClient.readSummaryCapability,
    ]);
    final source = BridgePointsBalanceSource(BridgePointsClient(host.session));
    addTearDown(source.dispose);
    final pending = await entered.future;
    final owner = pending.accountContext!;
    final generation = pending.sessionGeneration;
    final published = Completer<void>();
    source.state.addListener(() {
      if (source.state.value is PointsBalanceKnown && !published.isCompleted) {
        published.complete();
      }
    });

    await source.applyBalance(1, owner: owner, generation: generation - 1);
    await source.applyBalance(
      2,
      owner: BridgeAccountContext(
        environment: owner.environment,
        authority: owner.authority,
        subject: 'different-subject',
      ),
      generation: generation,
    );
    expect(source.state.value, isA<PointsBalanceHidden>());
    summary.complete({'schemaVersion': 1, 'balance': 17550});
    await published.future;
    expect(source.state.value, const PointsBalanceKnown(17550));

    await source.applyBalance(17000, owner: owner, generation: generation);
    expect(source.state.value, const PointsBalanceKnown(17000));
  });

  test(
    'a committed draw with no owner refreshes instead of applying its balance',
    () async {
      var balance = 200;
      final first = Completer<void>();
      final host = DailySignTestHost(
        (_) => {'schemaVersion': 1, 'balance': balance},
      );
      addTearDown(host.close);
      host.session.acceptHostCapabilities([
        BridgePointsClient.readSummaryCapability,
      ]);
      final source = BridgePointsBalanceSource(
        BridgePointsClient(host.session),
      );
      addTearDown(source.dispose);
      source.state.addListener(() {
        if (source.state.value == const PointsBalanceKnown(200) &&
            !first.isCompleted) {
          first.complete();
        }
      });
      await first.future.timeout(const Duration(seconds: 5));

      balance = 275;
      await source.applyDailySignReply(
        DailySignReply(
          DailySignStatus.ok,
          generation: host.session.activeGeneration,
          pointsBalance: 1,
        ),
      );
      expect(source.state.value, const PointsBalanceKnown(275));
      expect(
        host.seen.where(
          (request) => request.name == BridgePointsClient.readSummaryCapability,
        ),
        hasLength(2),
      );

      await source.applyDailySignReply(
        DailySignReply(
          DailySignStatus.ok,
          owner: host.seen.last.accountContext,
          generation: host.session.activeGeneration,
          pointsBalance: 300,
        ),
      );
      expect(source.state.value, const PointsBalanceKnown(300));
      expect(
        host.seen.where(
          (request) => request.name == BridgePointsClient.readSummaryCapability,
        ),
        hasLength(2),
      );
    },
  );

  test('a newer balance survives a delayed same-owner update', () async {
    const limit = Duration(seconds: 5);
    final initialSummary = Completer<BridgeEnvelope>();
    final pendingSummary = Completer<void>();
    final summaryReply = Completer<Map<String, Object?>>();
    final ownerQuery = Completer<void>();
    final ownerReply = Completer<Map<String, Object?>>();
    const signedIn = {'schemaVersion': 1, 'state': 'signedIn'};
    var holdOwner = false;
    final host = DailySignTestHost(
      (request) {
        expect(request.name, BridgePointsClient.readSummaryCapability);
        if (!initialSummary.isCompleted) {
          initialSummary.complete(request);
          return {'schemaVersion': 1, 'balance': 100};
        }
        pendingSummary.complete();
        return summaryReply.future;
      },
      handleAccount: (_) {
        if (!holdOwner) return signedIn;
        ownerQuery.complete();
        return ownerReply.future;
      },
    );
    addTearDown(host.close);
    host.session.acceptHostCapabilities([
      BridgePointsClient.readSummaryCapability,
    ]);
    final source = BridgePointsBalanceSource(BridgePointsClient(host.session));
    addTearDown(source.dispose);
    final initialPublished = Completer<void>();
    final newerPublished = Completer<void>();
    source.state.addListener(() {
      if (source.state.value == const PointsBalanceKnown(100) &&
          !initialPublished.isCompleted) {
        initialPublished.complete();
      }
      if (source.state.value == const PointsBalanceKnown(200) &&
          !newerPublished.isCompleted) {
        newerPublished.complete();
      }
    });
    final initial = await initialSummary.future.timeout(limit);
    await initialPublished.future.timeout(limit);

    holdOwner = true;
    final delayed = source.applyBalance(
      150,
      owner: initial.accountContext!,
      generation: initial.sessionGeneration,
    );
    await ownerQuery.future.timeout(limit);
    holdOwner = false;
    await host.pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: BridgePointsClient.changedEvent,
        sessionGeneration: initial.sessionGeneration,
        sequence: 1,
        payload: const {'schemaVersion': 1, 'balance': 200},
      ),
    );
    await newerPublished.future.timeout(limit);
    final refresh = source.refresh();

    // Refresh shares the in-flight account.getCurrent with the delayed update.
    // Its summary request can reach the host only after that lookup completes.
    ownerReply.complete(signedIn);
    await pendingSummary.future.timeout(limit);
    await delayed.timeout(limit);
    expect(source.state.value, const PointsBalanceKnown(200));

    summaryReply.complete({'schemaVersion': 1, 'balance': 250});
    await refresh.timeout(limit);
    expect(source.state.value, const PointsBalanceKnown(250));
  });
}
