import 'dart:async';

import 'bridge_client_session.dart';
import 'bridge_envelope.dart';
import 'daily_sign_bridge_models.dart';

final class DailySignBridge {
  DailySignBridge(this.session);

  static const readMethod = 'dailySign.read';
  static const detailMethod = 'dailySign.detail';
  static const drawMethod = 'dailySign.draw';
  static const probabilitiesMethod = 'dailySign.probabilities';

  final BridgeClientSession session;
  final _inFlight = <BridgeRequestOperation>{};
  int _epoch = 0;

  bool supports(String method) =>
      !session.isClosed && session.hostCapabilities.contains(method);

  void retire() {
    _epoch++;
    for (final operation in _inFlight.toList()) {
      unawaited(operation.cancel());
    }
  }

  Future<DailySignReply> read() => _request(readMethod);
  Future<DailySignReply> detail(String signId) =>
      _request(detailMethod, {'signId': signId});
  Future<DailySignReply> draw(String expectedDay) =>
      _request(drawMethod, {'expectedDay': expectedDay});
  Future<DailySignReply> probabilities() => _request(probabilitiesMethod);

  Future<DailySignReply> _request(
    String method, [
    Map<String, Object?> fields = const {},
  ]) async {
    const unsupported = DailySignReply(DailySignStatus.unsupported);
    const signedOut = DailySignReply(DailySignStatus.signedOut);
    if (!supports(method)) return unsupported;
    final scope = (
      _epoch,
      session.activeGeneration,
      session.connectionModeRevision,
    );
    bool current() =>
        scope ==
            (
              _epoch,
              session.activeGeneration,
              session.connectionModeRevision,
            ) &&
        !session.connectionModeChanging &&
        supports(method);
    if (!current()) return signedOut;
    try {
      final owner = await _send('account.getCurrent', const {
        'schemaVersion': 1,
      });
      if (!current()) return signedOut;
      if (owner.payload['schemaVersion'] != 1) {
        return const DailySignReply(DailySignStatus.failed);
      }
      if (owner.payload['state'] == 'credentialTemporarilyUnavailable') {
        return const DailySignReply(DailySignStatus.unavailable);
      }
      final accountContext = owner.accountContext;
      if (owner.payload['state'] != 'signedIn' || accountContext == null) {
        return signedOut;
      }
      final reply = await _send(method, {
        'schemaVersion': 1,
        ...fields,
      }, accountContext);
      return current()
          ? DailySignReply.decode(
              reply.payload,
              odds: method == probabilitiesMethod,
              owner: accountContext,
              generation: scope.$2,
            )
          : signedOut;
    } on BridgeClientException catch (error) {
      if (!current()) return signedOut;
      if (error is BridgeCancelledException ||
          error.code == 'dailySign.account_changed') {
        return const DailySignReply(
          DailySignStatus.signedOut,
          errorCode: 'dailySign.account_changed',
        );
      }
      return DailySignReply(
        error.retryable ? DailySignStatus.unavailable : DailySignStatus.failed,
        errorCode: error.code,
      );
    }
  }

  Future<BridgeEnvelope> _send(
    String method,
    Map<String, Object?> payload, [
    BridgeAccountContext? context,
  ]) async {
    final operation = session.beginRequest(
      method,
      payload: payload,
      accountContext: context,
    );
    _inFlight.add(operation);
    try {
      return await operation.future;
    } finally {
      _inFlight.remove(operation);
    }
  }
}
