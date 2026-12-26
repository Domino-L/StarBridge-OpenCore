import '../../platform/bridge/bridge_account_access.dart';
import 'marketplace_chat_read_state.dart';
import 'marketplace_port.dart';
import 'marketplace_read_round.dart';

/// Per-controller recovery rounds. A late refusal must be confirmed against
/// the recovered account before it can stop automatic reads.
class TradeChatRecoveryReads {
  TradeChatRecoveryReads(this.allowRetry);
  final bool Function() allowRetry;
  TradeChatAccountPhase phase = TradeChatAccountPhase.unknown;
  int revision = 0;
  int _owner = 0;
  bool sameAccountRecovering = false;

  void reset() {
    _owner++;
    phase = TradeChatAccountPhase.unknown;
    sameAccountRecovering = false;
  }

  bool update(TradeChatAccountPhase next) {
    sameAccountRecovering =
        next == TradeChatAccountPhase.recovering ||
        next == TradeChatAccountPhase.confirming &&
            (phase == TradeChatAccountPhase.ready || sameAccountRecovering);
    final recovered =
        next == TradeChatAccountPhase.ready &&
        (phase == TradeChatAccountPhase.recovering ||
            phase == TradeChatAccountPhase.confirming);
    phase = next;
    if (recovered) revision++;
    return recovered;
  }

  Future<MarketRow> read(
    MarketplaceReadRound? round,
    Future<MarketRow> Function() request,
  ) async {
    final started = revision, owner = _owner;
    final deadline = round ?? MarketplaceReadRound();
    var admitted = true;
    try {
      return await deadline.read(() async {
        try {
          return await request();
        } on MarketplaceTradeError catch (e) {
          if (!admitted || deadline.expired || owner != _owner) rethrow;
          if (started != revision &&
              allowRetry() &&
              phase == TradeChatAccountPhase.ready &&
              (e.code == 'marketplace.sign_in_required' ||
                  isTemporaryAccountCode(e.code))) {
            return request();
          }
          if (sameAccountRecovering &&
              e.code == 'marketplace.sign_in_required') {
            throw const MarketplaceTradeError(
              'account.credential_temporarily_unavailable',
            );
          }
          rethrow;
        }
      });
    } finally {
      admitted = false;
      if (round == null) deadline.close();
    }
  }
}
