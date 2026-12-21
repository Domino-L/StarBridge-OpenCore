import 'dart:async';

import '../../shared/discarded_async_result.dart';

/// Where an outgoing message is (2026-10-21 user choice "A2"): it is
/// shown at once, a clock marks it while sending, failures keep the text and
/// can be retried. [confirmed] stays visible until history returns its copy.
enum DirectOutgoingState { sending, failed, confirmed }

abstract base class OrderedOutgoing {
  OrderedOutgoing(this.id, this.text, this.time);
  final String id, text;
  Object get queueKey;
  final DateTime time;
  DirectOutgoingState state = DirectOutgoingState.sending;

  /// Rejection reason of a failed message ('unknown' when delivery stayed
  /// unconfirmed after the automatic retries).
  String? error;
  int attempts = 0;
  Future<void>? acceptance;
}

/// Oldest first: confirmed history with the user's failed messages placed at
/// the time they were written (2026-11-19: a failed bubble must not drop below
/// later messages that did go out). Messages still sending, or confirmed but
/// not yet in history, are returned separately and stay at the bottom.
({List<Object> timeline, List<M> pinned}) orderedMessageTimeline<
  H extends Object,
  M extends OrderedOutgoing
>(List<H> history, List<M> outgoing, DateTime Function(H) time) {
  final pinned = [
    for (final entry in outgoing)
      if (entry.state != DirectOutgoingState.failed) entry,
  ];
  final failed = [
    for (final entry in outgoing)
      if (entry.state == DirectOutgoingState.failed) entry,
  ];
  // Stable: equal times keep history first and failed entries in queue order.
  final order = List<int>.generate(failed.length, (i) => i)
    ..sort((a, b) {
      final byTime = failed[a].time.compareTo(failed[b].time);
      return byTime != 0 ? byTime : a.compareTo(b);
    });
  final timeline = <Object>[];
  var next = 0;
  for (final message in history) {
    while (next < order.length &&
        failed[order[next]].time.isBefore(time(message))) {
      timeline.add(failed[order[next++]]);
    }
    timeline.add(message);
  }
  while (next < order.length) {
    timeline.add(failed[order[next++]]);
  }
  return (timeline: timeline, pinned: pinned);
}

/// One active head per conversation. A retry reuses the original entry.
/// The owning transport supplies receipt validation and rejection semantics.
abstract base class OrderedSendQueue<
  M extends OrderedOutgoing,
  R extends Object
> {
  OrderedSendQueue({
    required this.changed,
    this.retryDelays = defaultRetryDelays,
    this.prepare,
    this.confirmed,
  });

  /// About half a minute of automatic retries, then the message shows failed.
  static const defaultRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 16),
  ];

  final void Function() changed;
  final List<Duration> retryDelays;
  final Future<void>? Function(M)? prepare;
  final void Function(M)? confirmed;
  final _entries = <M>[];
  final _inFlight = <String>{};
  final _preparations = <String, Future<bool>>{};
  final _retryTimers = <String, Timer>{};
  final _pauseTimers = <String, Timer>{};
  bool _paused = false;
  int _generation = 0;
  bool _disposed = false;

  Iterable<M> get entries => _entries;
  Future<R> Function(M)? resolveSender();
  bool confirms(M message, R result);
  String? rejection(R result);
  void Function(M, R) get onResult;

  bool get hasPending =>
      _entries.any((entry) => entry.state == DirectOutgoingState.sending);
  bool get hasUnconfirmed =>
      _entries.any((entry) => entry.state != DirectOutgoingState.confirmed);

  M submit(M message, {void Function(M)? created, void Function()? accepted}) {
    _entries.add(message);
    created?.call(message);
    // Persistence starts at acceptance, even while an earlier network send
    // owns this conversation. Delivery still waits for its serial turn.
    final generation = _generation;
    final preparation = prepare?.call(message);
    if (preparation == null) {
      accepted?.call();
    } else {
      final ready = preparation.then((_) {
        if (!_disposed && generation == _generation) {
          accepted?.call();
          changed();
        }
        return true;
      }, onError: (Object _) => false);
      _preparations[message.id] = ready;
      message.acceptance = ready.then<void>((_) {});
    }
    if (_paused) _expireWhilePaused(message);
    changed();
    _pump();
    return message;
  }

  void restoreFailed(M message) {
    if (_entries.any((entry) => entry.id == message.id)) return;
    message
      ..state = DirectOutgoingState.failed
      ..error = 'unknown';
    _entries.add(message);
    changed();
  }

  /// User retry of a failed message: same id and text, fresh retry budget.
  void retry(String id) {
    final message = _entries.where((entry) => entry.id == id).firstOrNull;
    if (_disposed || _paused || message == null) return;
    if (message.state != DirectOutgoingState.failed) return;
    message
      ..state = DirectOutgoingState.sending
      ..error = null
      ..attempts = 0;
    changed();
    _pump();
  }

  void pause() {
    if (_disposed || _paused) return;
    _paused = true;
    for (final entry in _entries) {
      if (entry.state == DirectOutgoingState.sending) _expireWhilePaused(entry);
    }
  }

  void _expireWhilePaused(M entry) {
    _pauseTimers[entry.id] = Timer(const Duration(minutes: 10), () {
      _pauseTimers.remove(entry.id);
      _fail(entry, 'identity_unavailable');
    });
  }

  void _cancelPauseTimers() {
    for (final timer in _pauseTimers.values) {
      timer.cancel();
    }
    _pauseTimers.clear();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _cancelPauseTimers();
    connectionRestored();
    _pump();
  }

  /// The live connection came back: resend waiting messages without backoff.
  void connectionRestored() {
    if (_disposed || _retryTimers.isEmpty) return;
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
    _pump();
  }

  void reconcileWhere(bool Function(M) matches) {
    final before = _entries.length;
    _entries.removeWhere((entry) {
      if (!matches(entry)) return false;
      entry.state = DirectOutgoingState.confirmed;
      confirmed?.call(entry);
      _preparations.remove(entry.id);
      _retryTimers.remove(entry.id)?.cancel();
      _pauseTimers.remove(entry.id)?.cancel();
      return true;
    });
    if (_entries.length != before) {
      changed();
      _pump();
    }
  }

  /// Account or session boundary: nothing carries over.
  void clear() {
    _generation++;
    _paused = false;
    _cancelPauseTimers();
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
    _inFlight.clear();
    _preparations.clear();
    _entries.clear();
  }

  void dispose() {
    _disposed = true;
    clear();
  }

  void _pump() {
    if (_disposed || _paused) return;
    // One message in flight per conversation keeps the order the user typed.
    final heads = <Object, M>{};
    final busy = <Object>{};
    for (final entry in _entries) {
      if (entry.state != DirectOutgoingState.sending) continue;
      if (_inFlight.contains(entry.id)) busy.add(entry.queueKey);
      heads.putIfAbsent(entry.queueKey, () => entry);
    }
    final generation = _generation;
    for (final head in heads.values) {
      if (_paused || generation != _generation) return;
      if (_inFlight.contains(head.id) ||
          busy.contains(head.queueKey) ||
          _retryTimers.containsKey(head.id)) {
        continue;
      }
      unawaited(_send(head));
    }
  }

  Future<void> _send(M message) async {
    final deliver = resolveSender();
    final generation = _generation;
    if (deliver == null) {
      _fail(message, 'unavailable');
      return;
    }
    _inFlight.add(message.id);
    message.attempts++;

    R? result;
    try {
      final preparation = _preparations.remove(message.id);
      if (preparation != null) {
        if (!await preparation) throw StateError('draft.pending_unavailable');
      } else {
        final retryPreparation = prepare?.call(message);
        if (retryPreparation != null) await retryPreparation;
      }
      if (_disposed || generation != _generation) return;
      if (_paused ||
          message.state != DirectOutgoingState.sending ||
          !_entries.contains(message)) {
        _inFlight.remove(message.id);
        return;
      }

      result = await deliver(message);
    } on DiscardedAsyncResult {
      _inFlight.remove(message.id);
      if (!_disposed &&
          generation == _generation &&
          _entries.contains(message)) {
        _fail(message, 'unknown');
        _pump();
      }
      return;
    } catch (_) {
      // An unconfirmed transport result consumes one automatic retry.
      result = null;
    }
    if (_disposed || generation != _generation) return;
    _inFlight.remove(message.id);
    if (!_entries.contains(message)) return;

    final error = result == null ? null : rejection(result);
    if (result != null && confirms(message, result)) {
      message.state = DirectOutgoingState.confirmed;
      onResult(message, result);
    } else if (message.state == DirectOutgoingState.failed) {
      return;
    } else if (_paused && (error == null || error == 'identity_unavailable')) {
      // Keep the same id for an uncertain delivery when the account recovers.
    } else if (error != null) {
      _fail(message, error);
      onResult(message, result!);
    } else if (message.attempts <= retryDelays.length) {
      final delay = retryDelays[message.attempts - 1];
      _retryTimers[message.id] = Timer(delay, () {
        _retryTimers.remove(message.id);
        _pump();
      });
    } else {
      _fail(message, 'unknown');
    }
    if (message.state != DirectOutgoingState.sending) {
      _pauseTimers.remove(message.id)?.cancel();
    }
    changed();
    _pump();
  }

  void _fail(M message, String error) {
    message
      ..state = DirectOutgoingState.failed
      ..error = error;
    changed();
  }
}
