import 'dart:async';

import 'marketplace_port.dart';
import 'marketplace_chat_recovery.dart';
import 'marketplace_chat_read_state.dart';
import 'marketplace_chat_thread_log.dart';

/// Focus subscriptions and one-shot operation authorization are independent.
class TradeChatFocus {
  bool needsFocus = false, _pendingRead = false, _newestApplied = false;
  int _revision = 0;
  int _pushRevision = 0;
  Future<void> _tail = Future.value();
  bool _running = false;
  final _writes = <Object, Future<MarketRow>>{};
  String? error;

  bool get pending => needsFocus || _pendingRead;
  List<int?>? periodicPages(TradeChatThreadLog log) => pending
      ? <int?>[null, if (log.hasGap) log.before]
      : log.periodic.next(log.hasGap, log.before);

  void reset({bool opening = false}) {
    _revision++;
    _running = false;
    needsFocus = opening;
    _pendingRead = false;
    _newestApplied = false;
    error = null;
  }

  bool refused(Object failure) {
    final code = tradeChatFocusRefusal(failure);
    if (code == null) return false;
    reset();
    error = code;
    return true;
  }

  void stale() {
    _newestApplied = false;
    _pendingRead = false;
  }

  void newestApplied() => _newestApplied = true;

  void Function() captureRead(void Function() apply) {
    final pushes = _pushRevision;
    return () {
      if (pushes == _pushRevision) apply();
    };
  }

  /// Pushes invalidate a prior read's local clearing, but never request a read.
  /// SCM only offers whole-conversation reads; a user action owns read intent.
  void messageMerged() => _pushRevision++;

  /// A caller deadline does not finish the actual transport. Keep that write
  /// exclusive until it really settles, even if another operation follows.
  Future<MarketRow> readOnce(Object owner, Future<MarketRow> Function() send) {
    if (_writes.containsKey(owner)) return Future.value({'confirmed': false});
    final write = Future<MarketRow>.sync(send);
    _writes[owner] = write;
    unawaited(
      write.then<void>(
        (_) {
          _writes.remove(owner);
        },
        onError: (Object _, StackTrace _) {
          _writes.remove(owner);
        },
      ),
    );
    return write;
  }

  /// An operation is one-shot, including failure or loss of admission. It must
  /// not arm a later background refresh or subscription.
  Future<void> userActivity({
    required bool hasUnread,
    required Future<void> Function() run,
  }) async {
    if (_running || !hasUnread) return;
    final revision = _revision;
    _pendingRead = true;
    try {
      await run();
    } finally {
      if (revision == _revision) {
        _pendingRead = false;
      }
    }
  }

  // Chain the actual transport future, so a timeout in the caller cannot let
  // an old in-flight subscription land after its queued release.
  Future<MarketRow> serialize(Future<MarketRow> Function() request) {
    final result = _tail.then((_) => request());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> run({
    bool authorize = false,
    required bool Function() eligible,
    required TradeChatRecoveryReads recovery,
    required Future<MarketRow> Function() focus,
    required bool Function(Object) focusFailed,
    required MarketRow? Function() row,
    required Future<bool> Function(bool Function()) read,
  }) async {
    final revision = _revision;
    bool admitted() => revision == _revision && _newestApplied && eligible();
    if (_running || !pending || !admitted()) return;
    _running = true;
    try {
      if (needsFocus) {
        try {
          await recovery.read(
            null,
            () => serialize(() {
              if (!admitted()) return Future.value(<String, Object?>{});
              return focus();
            }),
          );
        } on Object catch (e) {
          if (revision != _revision) return;
          if (focusFailed(e)) return;
        }
        // A hidden window may retry its subscription, never its old operation.
        if (!admitted()) return;
        needsFocus = false;
      }
      if (!authorize || !_pendingRead || !admitted()) return;
      final conversation = row();
      // A placeholder cannot authorize this operation. A later list needs new input.
      if (conversation == null ||
          conversation['_provisional'] == true ||
          conversation['_staleUnread'] == true) {
        return;
      }
      _pendingRead = false;
      if ((conversation['unread'] as num? ?? 0) > 0) {
        final confirmed = await read(admitted);
        if (revision == _revision && !confirmed) {
          _pendingRead = needsFocus = true;
        }
      }
    } finally {
      if (revision == _revision) _running = false;
    }
  }
}
