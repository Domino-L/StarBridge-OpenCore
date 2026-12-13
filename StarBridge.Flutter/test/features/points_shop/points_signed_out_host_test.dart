import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_balance_source.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_client.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance_capsule.dart';
import 'package:starbridge_flutter/features/points_shop/points_intro_store.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../daily_sign/daily_sign_fakes.dart';

// The relevant subset of AccountBridgeRuntime.AdvertisedCapabilities. Neither
// an unauthenticated host nor an account without profile.read advertises points.*.
const _accountOnly = ['account.read'];
const _withPoints = ['account.read', 'points.readSummary'];
const _signedOut = {'schemaVersion': 1, 'state': 'signedOut'};
const _signedIn = {'schemaVersion': 1, 'state': 'signedIn'};

BridgePointsBalanceSource _source(DailySignTestHost host) {
  addTearDown(host.close);
  final source = BridgePointsBalanceSource(BridgePointsClient(host.session));
  addTearDown(source.dispose);
  return source;
}

void main() {
  testWidgets('account-only signed-out host shows the capsule semantics', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    final host = DailySignTestHost(
      (_) => fail('No points request is allowed while signed out'),
      handleAccount: (_) => _signedOut,
    );
    host.session.acceptHostCapabilities(_accountOnly);
    final source = _source(host);
    await t.pumpWidget(
      scopedApp(
        Scaffold(
          body: PointsBalanceCapsule(
            source: source,
            intro: InMemoryPointsIntroStore(isSeen: true),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.pumpAndSettle();

    expect(source.state.value, isA<PointsBalanceSignedOut>());
    final capsule = find.byKey(const Key('top-points-capsule'));
    expect(capsule, findsOneWidget);
    expect(
      t.getSemantics(capsule).label,
      AppStrings.of(t.element(capsule)).text('points.capsule.signedOutLabel'),
    );
    expect(
      host.seen.map((request) => request.name),
      everyElement('account.getCurrent'),
    );
    semantics.dispose();
  });

  testWidgets(
    'sign-out and sign-in refresh after generation and capability changes',
    (t) async {
      var signedIn = true;
      final host = DailySignTestHost(
        (_) => {'schemaVersion': 1, 'balance': 800},
        handleAccount: (_) => signedIn ? _signedIn : _signedOut,
      );
      host.session.acceptHostCapabilities(_withPoints);
      final source = _source(host);
      await t.pumpAndSettle();
      expect(source.state.value, const PointsBalanceKnown(800));

      signedIn = false;
      host.session.advanceGeneration(2);
      host.session.acceptHostCapabilities(_accountOnly);
      await t.pumpAndSettle();
      expect(source.state.value, isA<PointsBalanceSignedOut>());
      expect(host.seen.last.name, 'account.getCurrent');
      expect(host.seen.last.sessionGeneration, 2);

      signedIn = true;
      host.session.advanceGeneration(3);
      host.session.acceptHostCapabilities(_withPoints);
      await t.pumpAndSettle();
      expect(source.state.value, const PointsBalanceKnown(800));
      expect(host.seen.last.name, 'points.readSummary');
      expect(host.seen.last.sessionGeneration, 3);
    },
  );

  testWidgets('generation-only change refreshes the balance', (t) async {
    var balance = 100;
    final host = DailySignTestHost(
      (_) => {'schemaVersion': 1, 'balance': balance},
    );
    host.session.acceptHostCapabilities(_withPoints);
    final source = _source(host);
    await t.pumpAndSettle();
    expect(source.state.value, const PointsBalanceKnown(100));
    balance = 200;
    host.session.advanceGeneration(2);
    await t.pumpAndSettle();
    expect(source.state.value, const PointsBalanceKnown(200));
    expect(host.seen.last.sessionGeneration, 2);
  });

  testWidgets('capability-only change refreshes account state and balance', (
    t,
  ) async {
    var signedIn = true;
    final host = DailySignTestHost(
      (_) => {'schemaVersion': 1, 'balance': 800},
      handleAccount: (_) => signedIn ? _signedIn : _signedOut,
    );
    host.session.acceptHostCapabilities(_withPoints);
    final source = _source(host);
    await t.pumpAndSettle();
    expect(source.state.value, const PointsBalanceKnown(800));
    signedIn = false;
    host.session.acceptHostCapabilities(_accountOnly);
    await t.pumpAndSettle();
    expect(source.state.value, isA<PointsBalanceSignedOut>());
    signedIn = true;
    host.session.acceptHostCapabilities(_withPoints);
    await t.pumpAndSettle();
    expect(source.state.value, const PointsBalanceKnown(800));
  });

  for (final state in ['signedIn', 'invalid']) {
    testWidgets('account-only $state reply keeps the capsule hidden', (
      t,
    ) async {
      final host = DailySignTestHost(
        (_) => fail('No points request without points capabilities'),
        handleAccount: (_) => {'schemaVersion': 1, 'state': state},
      );
      host.session.acceptHostCapabilities(_accountOnly);
      final source = _source(host);
      await t.pumpAndSettle();
      expect(source.state.value, isA<PointsBalanceHidden>());
      expect(host.seen, isNotEmpty);
    });
  }

  for (final version in <Object?>[null, 2, '1']) {
    testWidgets(
      'account-only invalid schema $version keeps the capsule hidden',
      (t) async {
        final host = DailySignTestHost(
          (_) => fail('No points request without points capabilities'),
          handleAccount: (_) => {
            'schemaVersion': ?version,
            'state': 'signedOut',
          },
        );
        host.session.acceptHostCapabilities(_accountOnly);
        final source = _source(host);
        await t.pumpAndSettle();
        expect(source.state.value, isA<PointsBalanceHidden>());
        expect(host.seen, isNotEmpty);
      },
    );
  }

  testWidgets('account-only failed getCurrent keeps the capsule hidden', (
    t,
  ) async {
    final host = DailySignTestHost(
      (_) => fail('No points request without points capabilities'),
      handleAccount: (_) => _signedOut,
      bridgeError: (_) => const BridgeErrorBody(
        code: 'account.unavailable',
        message: 'Unavailable',
        retryable: true,
      ),
    );
    host.session.acceptHostCapabilities(_accountOnly);
    final source = _source(host);
    await t.pumpAndSettle();
    expect(source.state.value, isA<PointsBalanceHidden>());
    expect(host.seen, isNotEmpty);
  });

  testWidgets(
    'missing account.read keeps the capsule hidden without requests',
    (t) async {
      final host = DailySignTestHost((_) => fail('No account capability'));
      host.session.acceptHostCapabilities([]);
      final source = _source(host);
      await t.pumpAndSettle();
      expect(source.state.value, isA<PointsBalanceHidden>());
      expect(host.seen, isEmpty);
    },
  );

  testWidgets('retired signed-out reply cannot replace a newer balance', (
    t,
  ) async {
    final oldReply = Completer<Map<String, Object?>>();
    var hold = true;
    final host = DailySignTestHost(
      (_) => {'schemaVersion': 1, 'balance': 800},
      handleAccount: (_) => hold ? oldReply.future : _signedIn,
    );
    host.session.acceptHostCapabilities(_accountOnly);
    final source = _source(host);
    await t.pumpAndSettle();
    expect(host.seen, hasLength(1));
    hold = false;
    host.session.advanceGeneration(2);
    host.session.acceptHostCapabilities(_withPoints);
    await t.pumpAndSettle();
    expect(source.state.value, const PointsBalanceKnown(800));
    oldReply.complete(_signedOut);
    await t.pumpAndSettle();
    expect(source.state.value, const PointsBalanceKnown(800));
  });
}
