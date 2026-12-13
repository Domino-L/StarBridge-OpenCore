import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';

sealed class PointsReply {
  const PointsReply();
}

final class PointsSuccess extends PointsReply {
  const PointsSuccess(
    this.fields, {
    required this.owner,
    required this.generation,
  });

  final Map<String, Object?> fields;
  final BridgeAccountContext owner;
  final int generation;
}

final class PointsNotLive extends PointsReply {
  const PointsNotLive();
}

final class PointsAccountSignedOut extends PointsReply {
  const PointsAccountSignedOut();
}

enum PointsRejection {
  insufficient('insufficient'),
  priceChanged('price_changed'),
  alreadyOwned('already_owned'),
  giftUnavailable('gift_unavailable'),
  limitReached('limit_reached'),
  backfillPending('backfill_pending');

  const PointsRejection(this.code);
  final String code;
}

final class PointsRejected extends PointsReply {
  const PointsRejected(this.reason);

  final PointsRejection reason;
}

final class BridgePointsClient {
  const BridgePointsClient(this.session);

  static const readSummaryCapability = 'points.readSummary';
  static const redeemCapability = 'points.redeem';
  static const changedEvent = 'points.changed';

  final BridgeClientSession session;

  Future<PointsReply> readSummary() =>
      _request(readSummaryCapability, const {});

  Future<PointsReply> readCatalog() => _request('points.readCatalog', const {});

  Future<PointsReply> readOwned() => _request('points.readOwned', const {});

  Future<PointsReply> readEntries({int? before, int limit = 50}) =>
      _request('points.readEntries', {'before': ?before, 'limit': limit});

  /// [stillAllowed] is checked after the account read, right before sending:
  /// a confirmation may outlive the service state it was shown for.
  Future<PointsReply> redeem({
    required String requestId,
    required String itemId,
    required int expectedPrice,
    bool Function()? stillAllowed,
  }) => _request(redeemCapability, {
    'requestId': requestId,
    'itemId': itemId,
    'expectedPrice': expectedPrice,
  }, stillAllowed: stillAllowed);

  Future<PointsReply> syncScm({BridgeAccountContext? owner, int? generation}) =>
      _request(
        'points.syncScm',
        const {},
        expectedOwner: owner,
        expectedGeneration: generation,
      );

  Future<PointsReply> _request(
    String name,
    Map<String, Object?> fields, {
    BridgeAccountContext? expectedOwner,
    int? expectedGeneration,
    bool Function()? stillAllowed,
  }) async {
    if (!session.hostCapabilities.contains(name)) return const PointsNotLive();
    final generation = session.activeGeneration;
    if (expectedGeneration != null && expectedGeneration != generation) {
      return const PointsNotLive();
    }
    final owner = await readOwner(generation);
    if (owner == null) return const PointsAccountSignedOut();
    if (expectedOwner != null && !ownerMatches(owner, expectedOwner)) {
      return const PointsNotLive();
    }
    if (generation != session.activeGeneration ||
        !session.hostCapabilities.contains(name) ||
        stillAllowed?.call() == false) {
      return const PointsNotLive();
    }

    final response = await session.request(
      name,
      accountContext: owner,
      payload: {'schemaVersion': 1, ...fields},
    );
    _requireGeneration(generation, response);
    final payload = response.payload;
    if (!ownerMatches(response.accountContext, owner) ||
        payload['schemaVersion'] is! int ||
        payload['schemaVersion'] != 1) {
      throw const BridgeClientException('points.invalid');
    }
    if (payload.length == 2 && payload['state'] == 'notLive') {
      return const PointsNotLive();
    }
    if (payload.containsKey('rejected')) {
      if (name == 'points.redeem') {
        for (final reason in PointsRejection.values) {
          if (reason.code == payload['rejected']) return PointsRejected(reason);
        }
      }
      throw const BridgeClientException('points.invalid');
    }
    return PointsSuccess(
      Map.unmodifiable(payload),
      owner: owner,
      generation: generation,
    );
  }

  Future<BridgeAccountContext?> readOwner(int generation) async {
    final current = await session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    _requireGeneration(generation, current);
    if (current.payload['schemaVersion'] is! int ||
        current.payload['schemaVersion'] != 1) {
      throw const BridgeClientException('points.account_unavailable');
    }
    final owner = current.accountContext;
    final accountState = current.payload['state'];
    if (accountState == 'signedOut') return null;
    if (accountState != 'signedIn' || owner == null) {
      throw const BridgeClientException('points.account_unavailable');
    }
    return owner;
  }

  static bool ownerMatches(
    BridgeAccountContext? current,
    BridgeAccountContext owner,
  ) =>
      current?.environment == owner.environment &&
      current?.authority == owner.authority &&
      current?.subject == owner.subject;

  void _requireGeneration(int expected, BridgeEnvelope response) {
    final active = session.activeGeneration;
    if (expected != active || response.sessionGeneration != expected) {
      throw BridgeStaleGenerationException(expected, active);
    }
  }
}
