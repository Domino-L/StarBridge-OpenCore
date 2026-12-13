import 'dart:async';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'bridge_points_balance_source.dart';
import 'bridge_points_client.dart' as bridge;
import 'points_balance.dart';
import 'points_shop_models.dart';
import 'points_shop_wire.dart';

final class BridgePointsShopPort implements PointsShopPort {
  const BridgePointsShopPort(this.client, {this.balance});

  final bridge.BridgePointsClient client;
  final BridgePointsBalanceSource? balance;

  @override
  bool get canRedeem => client.session.hostCapabilities.contains(
    bridge.BridgePointsClient.redeemCapability,
  );

  Future<PointsRead<T>> _read<T>(
    Future<bridge.PointsReply> Function() request,
    T Function(Map<String, Object?>) parse,
  ) async {
    try {
      return switch (await request()) {
        bridge.PointsSuccess(:final fields) => PointsReadOk(parse(fields)),
        bridge.PointsNotLive() => PointsNotLive<T>(),
        bridge.PointsAccountSignedOut() => PointsSignedOut<T>(),
        bridge.PointsRejected() => PointsUnreachable<T>(),
      };
    } on BridgeClientException {
      return PointsUnreachable<T>();
    } on BridgeFormatException {
      return PointsUnreachable<T>();
    } on FormatException {
      return PointsUnreachable<T>();
    }
  }

  @override
  Future<PointsRead<PointsSummary>> summary() =>
      _read(client.readSummary, parsePointsSummary);

  @override
  Future<PointsRead<PointsCatalog>> catalog() =>
      _read(client.readCatalog, parsePointsCatalog);

  @override
  Future<PointsRead<List<PointsOwnedItem>>> owned() =>
      _read(client.readOwned, parsePointsOwned);

  @override
  Future<PointsRead<PointsEntriesPage>> entries({
    int? before,
    int limit = 50,
  }) => _read(
    () => client.readEntries(before: before, limit: limit),
    parsePointsEntries,
  );

  @override
  Future<PointsRedeemOutcome> redeem({
    required String requestId,
    required String itemId,
    required int expectedPrice,
  }) async {
    try {
      final reply = await client.redeem(
        requestId: requestId,
        itemId: itemId,
        expectedPrice: expectedPrice,
        stillAllowed: () => switch (balance?.state.value) {
          PointsBalanceHidden() || PointsBalanceSignedOut() => false,
          _ => true,
        },
      );
      switch (reply) {
        case bridge.PointsSuccess(
          :final fields,
          :final owner,
          :final generation,
        ):
          if (fields['itemId'] != itemId) {
            return const PointsRedeemUnreachable();
          }
          final outcome = parsePointsRedeemed(fields);
          unawaited(
            balance?.applyBalance(
              outcome.balance,
              owner: owner,
              generation: generation,
            ),
          );
          return outcome;
        case bridge.PointsRejected(:final reason):
          return PointsRedeemRejected(pointsRedeemCodeOf(reason.code)!);
        case bridge.PointsNotLive():
          return const PointsRedeemUnreachable(retryable: false, notLive: true);
        case bridge.PointsAccountSignedOut():
          return const PointsRedeemUnreachable(retryable: false);
      }
    } on BridgeClientException catch (error) {
      return PointsRedeemUnreachable(
        retryable:
            error.retryable ||
            error is BridgeDisconnectedException ||
            error.code == 'bridge.timeout',
      );
    } on BridgeFormatException {
      return const PointsRedeemUnreachable();
    } on FormatException {
      return const PointsRedeemUnreachable();
    }
  }
}
