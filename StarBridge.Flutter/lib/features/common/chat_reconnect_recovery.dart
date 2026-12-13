import 'dart:async';

import 'package:flutter/foundation.dart';

/// Limits for re-reading an open chat after its live connection came back
/// (0.7.4 TODO 77). Only a real interruption counts, and a flapping
/// connection cannot turn into a storm of reads.
abstract final class ChatRereadLimits {
  /// Shorter ill health is jitter, not an interruption (as the chat notice).
  static const disconnectAtLeast = Duration(seconds: 3);

  /// Two automatic re-reads are at least this far apart.
  static const minimumGap = Duration(seconds: 30);

  /// At most [maxPerWindow] automatic re-reads within [window].
  static const window = Duration(minutes: 10);
  static const maxPerWindow = 4;

  /// How often the existing health signal is looked at (no IO).
  static const poll = Duration(milliseconds: 500);

  /// A recovery still running after this no longer blocks the next one.
  static const giveUpAfter = Duration(minutes: 1);
}

/// Re-reads an open chat once when its live connection goes from healthy to
/// interrupted (for at least [ChatRereadLimits.disconnectAtLeast]) and back.
///
/// Reads the existing health signal only: start-up is never an interruption,
/// a steady connection never re-reads, and without a health source (null)
/// nothing ever happens. A recovery that is skipped by the limits is dropped,
/// not deferred; the user's own refresh is never limited.
final class ChatReconnectRecovery {
  ChatReconnectRecovery({
    required this.healthy,
    required this.recover,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Recovers by waking an existing reception schedule (it reads only while
  /// visible, and queues one more read instead of dropping a busy one).
  ChatReconnectRecovery.waking(this.healthy, void Function() wake)
    : recover = (() async => wake()),
      _now = DateTime.now;

  final bool? Function() healthy;
  final Future<void> Function() recover;
  final DateTime Function() _now;
  final _recent = <DateTime>[];
  Timer? _poll;
  DateTime? _illSince;
  bool _seenHealthy = false, _interrupted = false, _running = false;
  bool _disposed = false;

  /// Re-reads started so far (diagnostics and tests).
  int get recoveries => _started;
  int _started = 0;

  void start() {
    if (_disposed) return;
    _poll ??= Timer.periodic(ChatRereadLimits.poll, (_) => check());
    check();
  }

  /// Stops watching; a later start begins anew. The limits are kept: stopping
  /// and starting never resets them.
  void stop() {
    _poll?.cancel();
    _poll = null;
    _illSince = null;
    _interrupted = false;
    _seenHealthy = false;
  }

  @visibleForTesting
  void check() {
    if (_disposed) return;
    final value = healthy();
    if (value == null) return;
    final now = _now();
    if (!value) {
      if (!_seenHealthy) return;
      final since = _illSince ??= now;
      if (now.difference(since) >= ChatRereadLimits.disconnectAtLeast) {
        _interrupted = true;
      }
      return;
    }
    _seenHealthy = true;
    _illSince = null;
    if (!_interrupted) return;
    _interrupted = false;
    _attempt(now);
  }

  void _attempt(DateTime now) {
    if (_running) return;
    _recent.removeWhere((at) => now.difference(at) >= ChatRereadLimits.window);
    if (_recent.isNotEmpty &&
        now.difference(_recent.last) < ChatRereadLimits.minimumGap) {
      return;
    }
    if (_recent.length >= ChatRereadLimits.maxPerWindow) return;
    _recent.add(now);
    _running = true;
    _started++;
    // A recovery that never ends must not stop all later ones.
    unawaited(
      Future<void>.sync(recover)
          .timeout(ChatRereadLimits.giveUpAfter)
          .catchError((Object _) {})
          .whenComplete(() => _running = false),
    );
  }

  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _poll = null;
  }
}
