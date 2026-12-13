import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_client.dart'
    as bridge;
import 'package:starbridge_flutter/features/points_shop/bridge_points_shop_port.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../daily_sign/daily_sign_fakes.dart';

Future<PointsRedeemOutcome> redeem(PointsShopPort port, {int price = 0}) =>
    port.redeem(
      requestId: '3f0c539a-dc23-4cac-8f07-9226a4ac7a55',
      itemId: 'visor.nightshade-v2',
      expectedPrice: price,
    );

void main() {
  test(
    'no capability or an explicit not-live reply produces PointsNotLive',
    () async {
      final host = DailySignTestHost(
        (_) => {'schemaVersion': 1, 'state': 'notLive'},
        supported: false,
      );
      addTearDown(host.close);
      final port = BridgePointsShopPort(
        bridge.BridgePointsClient(host.session),
      );
      expect(await port.summary(), isA<PointsNotLive<PointsSummary>>());
      expect(host.seen, isEmpty);
      host.session.acceptHostCapabilities([
        bridge.BridgePointsClient.readSummaryCapability,
      ]);
      expect(await port.summary(), isA<PointsNotLive<PointsSummary>>());
    },
  );

  test('retryable bridge errors become unreachable outcomes', () async {
    final host = DailySignTestHost(
      (_) => {},
      bridgeError: (_) => const BridgeErrorBody(
        code: 'points.unavailable',
        message: 'Unavailable',
        retryable: true,
      ),
    );
    addTearDown(host.close);
    host.session.acceptHostCapabilities([
      bridge.BridgePointsClient.readSummaryCapability,
      'points.redeem',
    ]);
    final port = BridgePointsShopPort(bridge.BridgePointsClient(host.session));
    expect(await port.summary(), isA<PointsUnreachable<PointsSummary>>());
    expect(
      await redeem(port),
      isA<PointsRedeemUnreachable>().having(
        (failure) => failure.retryable,
        'retryable',
        isTrue,
      ),
    );
  });

  const codes = {
    'insufficient': PointsRedeemCode.insufficient,
    'price_changed': PointsRedeemCode.priceChanged,
    'already_owned': PointsRedeemCode.alreadyOwned,
    'gift_unavailable': PointsRedeemCode.giftUnavailable,
    'limit_reached': PointsRedeemCode.limitReached,
    'backfill_pending': PointsRedeemCode.backfillPending,
  };
  for (final entry in codes.entries) {
    test('forwards the 409 code ${entry.key}', () async {
      final host = DailySignTestHost(
        (_) => {'schemaVersion': 1, 'rejected': entry.key},
      );
      addTearDown(host.close);
      host.session.acceptHostCapabilities(['points.redeem']);
      final port = BridgePointsShopPort(
        bridge.BridgePointsClient(host.session),
      );
      expect(
        await redeem(port),
        isA<PointsRedeemRejected>().having(
          (failure) => failure.code,
          'code',
          entry.value,
        ),
      );
    });
  }

  test(
    'forwards paging and parses all five successful response shapes',
    () async {
      final host = DailySignTestHost(
        (request) => switch (request.name) {
          'points.readSummary' => {
            'schemaVersion': 1,
            'balance': 200,
            'spentTotal': 0,
            'earnedTotal': 200,
          },
          'points.readCatalog' => {
            'schemaVersion': 1,
            'items': [],
            'quality': {},
            'milestones': {},
          },
          'points.readOwned' => {
            'schemaVersion': 1,
            'items': [],
            'legacyEntitlements': ['overlay.skin.verdict'],
          },
          'points.readEntries' => {
            'schemaVersion': 1,
            'entries': [],
            'nextBefore': 4,
          },
          'points.redeem' => {
            'schemaVersion': 1,
            'itemId': 'visor.nightshade-v2',
            'price': 0,
            'balance': 200,
          },
          _ => throw StateError(request.name),
        },
      );
      addTearDown(host.close);
      host.session.acceptHostCapabilities([
        bridge.BridgePointsClient.readSummaryCapability,
        'points.readCatalog',
        'points.readOwned',
        'points.readEntries',
        'points.redeem',
      ]);
      final port = BridgePointsShopPort(
        bridge.BridgePointsClient(host.session),
      );
      expect(
        (await port.summary() as PointsReadOk<PointsSummary>).value.balance,
        200,
      );
      expect(
        (await port.catalog() as PointsReadOk<PointsCatalog>).value.items,
        isEmpty,
      );
      final owned = (await port.owned() as PointsReadOk<List<PointsOwnedItem>>)
          .value
          .single;
      expect(
        (owned.itemId, owned.legacyQualification),
        ('overlay.skin.verdict', true),
      );
      expect(
        (await port.entries(
          before: 8,
          limit: 12,
        ) as PointsReadOk<PointsEntriesPage>).value.nextBefore,
        4,
      );
      expect(host.seen.last.payload, {
        'schemaVersion': 1,
        'before': 8,
        'limit': 12,
      });
      final result = await redeem(port) as PointsRedeemed;
      expect(
        (result.price, result.balance, result.redemptionId),
        (0, 200, null),
      );
      expect(host.seen.last.payload['expectedPrice'], 0);
    },
  );
}
