import 'dart:async';

import 'marketplace_chat_read_state.dart';
import 'marketplace_chat_recovery.dart';
import 'marketplace_chat_unread.dart';
import 'marketplace_port.dart';
import 'marketplace_read_round.dart';

/// Failures inspect ordering without consuming the total's application proof.
/// A recovered account confirms a late refusal once, with a new query ticket.
({void Function(int) apply, bool Function(Object) currentFailure})
captureTradeChatTotalQuery(
  TradeChatUnreadLedger unread,
  TradeChatRecoveryReads recovery,
  bool Function() owner,
  void Function(int) apply,
  Future<void> Function() reload,
) {
  final query = unread.query(), generation = recovery.revision;
  return (
    apply: (count) {
      if (owner() && query.fresh()) apply(count);
    },
    currentFailure: (error) {
      if (!owner() || unread.newerIssued(query.id) || !query.current()) {
        return false;
      }
      if (generation != recovery.revision &&
          isTradeChatAuthorizationFailure(error)) {
        unawaited(reload());
        return false;
      }
      return true;
    },
  );
}

/// Only independent pending confirmations may accept a fresh late scalar.
/// Ordinary refresh/standalone reads apply data after their deadline check.
Future<void> readTradeChatTotal(
  TradeChatRecoveryReads recovery,
  MarketplaceReadRound? round,
  Future<MarketRow> Function() request,
  void Function(int) apply, {
  required bool confirmLate,
}) async {
  void confirm(MarketRow data) {
    if (data['count'] case final num count) apply(count.toInt());
  }

  final data = await recovery.read(
    round,
    confirmLate
        ? () async {
            final data = await request();
            confirm(data);
            return data;
          }
        : request,
  );
  if (!confirmLate) confirm(data);
}

/// A confirmed read needs an authoritative total, even without an open view.
/// Only this pending confirmation owns a timer; there is no idle polling.
class TradeChatTotalRetry {
  TradeChatTotalRetry(this.query, this.allowed);

  final Future<void> Function() query;
  final bool Function() allowed;
  static const delays = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 45),
  ];
  Timer? _timer;
  bool _pending = false, _paused = false;
  int revision = 0, _attempt = 0;
  ({bool pending, bool timer}) get state =>
      (pending: _pending, timer: _timer != null);

  /// Admit one independent confirmation at batch start, through the ledger's
  /// existing query entry. The normal unread stage consumes that admission
  /// without awaiting or requeuing it, even if it finishes before the list.
  /// With no pending confirmation, the original shared-round read is unchanged.
  Future<void> Function(MarketplaceReadRound) refreshUnread(
    Future<void> Function(MarketplaceReadRound) shared,
  ) {
    if (!_pending) return shared;
    unawaited(query());
    return (_) async {};
  }

  // Hiding and budget exhaustion stop work, not the account's confirmation.
  void setActive(bool active) {
    _paused = !active;
    if (!active) stop();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> retry({bool wake = false}) async {
    if (_pending && allowed() && (wake || !_paused)) await query();
  }

  Future<T> subscribed<T>(Future<T> Function() subscribe) async {
    final started = revision;
    final result = await subscribe();
    if (started == revision) unawaited(retry());
    return result;
  }

  void begin() {
    if (_pending) return;
    revision++;
    _pending = true;
    _attempt = 0;
  }

  void failed(int started) {
    if (started != revision || !_pending || _timer != null) return;
    if (_paused || !allowed() || _attempt == delays.length) {
      stop();
      return;
    }
    final delay = delays[_attempt++];
    _timer = Timer(delay, () {
      _timer = null;
      if (started != revision || !_pending) return;
      if (_paused || !allowed()) return stop();
      unawaited(query());
    });
  }

  void cancel() {
    revision++;
    _pending = false;
    _attempt = 0;
    stop();
  }
}
