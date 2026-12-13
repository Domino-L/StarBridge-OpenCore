import 'dart:async';

import 'package:flutter/services.dart';
import '../../features/account/account_models.dart';

import '../../shared/discarded_async_result.dart';

/// A stale completion is control flow, never a transport/identity failure.
final class WindowStaleResult extends PlatformException
    implements DiscardedAsyncResult {
  WindowStaleResult() : super(code: 'window.stale');
}

/// Shared by all adapters belonging to one window, including its primary relay.
final class WindowGeneration {
  int instance = 0;
  int account = 0;
  Object? _state, _scope;
  bool _closed = false;
  final _reissues = <Object, void Function()>{};
  final _issued = <Object>{};
  static final _retryZone = Object();

  (int, int) get stamp => (instance, account);
  bool isCurrent((int, int) sent) => !_closed && sent == stamp;
  void followAccount(int opening, AccountProjection? projection, Object? scope) =>
      update(opening: opening, state: projection?.sessionState, scope: scope);

  void update({required int opening, Object? state, Object? scope}) {
    final previous = stamp;
    instance = opening;
    if (_state != state || _scope != scope) {
      _state = state;
      _scope = scope;
      account++;
    }
    if (previous == stamp) return;
    _issued.clear();
    final pending = Map.of(_reissues);
    _reissues.clear();
    for (final entry in pending.entries) {
      reissueOnce(entry.key, entry.value);
    }
  }

  /// Re-issue signals are coalesced per key and generation. A retry cannot
  /// register another retry, including when it itself becomes stale.
  void reissueOnce(Object key, void Function() reissue) {
    if (_closed || !_issued.add(key)) return;
    _reissues[key] = reissue;
    final current = stamp;
    scheduleMicrotask(() {
      if (isCurrent(current) && identical(_reissues[key], reissue)) {
        _reissues.remove(key);
        runZoned(reissue, zoneValues: {_retryZone: true});
      }
    });
  }

  Future<T> guarded<T>(
    Future<T> Function() send, {
    Object? key,
    void Function()? reissue,
  }) async {
    final sent = stamp;
    final retry = Zone.current[_retryZone] != true ? reissue : null;
    if (_closed) throw WindowStaleResult();
    if (key != null && retry != null) _reissues[key] = retry;
    try {
      final result = await send();
      if (!isCurrent(sent)) throw WindowStaleResult();
      if (key != null && identical(_reissues[key], retry)) {
        _reissues.remove(key);
      }
      return result;
    } catch (error) {
      // The transport can report retirement before its snapshot reaches this
      // engine. Preserve the same discard control flow across that boundary.
      if (!isCurrent(sent) ||
          error is PlatformException &&
              (error.code == 'window.stale' || error.code == 'window.closed')) {
        throw WindowStaleResult();
      }
      rethrow;
    }
  }

  void close() {
    _closed = true;
    _reissues.clear();
  }
}
