import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Whether the window choice (D346 A) can be reached from here at all, for a
/// port whose route can be missing or come and go (the in-game menu reaches
/// the Host only through the primary's page relay).
abstract interface class MenuExternalBrowserReach {
  /// False where it can never be read: the menu preview opened from the
  /// client has no page relay. Shown greyed with a reason, never retried.
  bool get reachable;

  /// Last read failure: noAnswer, clientStarting, refused, readTimeout,
  /// readRefused, or readInvalid; null before a failure or after success.
  String? get problem;

  /// Whether the relay has stopped retrying its greeting.
  bool get stopped;

  /// Asks the relay to greet again after it stopped retrying.
  void retry();

  /// While false nothing is retried; [changes] fires when it may be again.
  bool get shown;
  Listenable get changes;
}

/// Reads again after a read that could not finish: 2, 4, 8, 16, then every
/// 30 seconds, only while [MenuExternalBrowserReach.shown], and at once when
/// the reach changes. Build124 feedback 11-29: one failed read used to leave
/// "could not read" until the settings were opened again.
final class MenuExternalBrowserReadRetry {
  MenuExternalBrowserReadRetry(this._reach, this._read) {
    _reach?.changes.addListener(_changed);
  }

  final MenuExternalBrowserReach? _reach;
  final void Function() _read;
  Timer? _timer;
  int _delay = 2;
  bool _waiting = false, _disposed = false;

  bool get _shown => _reach?.shown ?? true;

  void failed() {
    if (_disposed) return;
    _waiting = true;
    _timer?.cancel();
    _timer = Timer(Duration(seconds: _delay), _fire);
    _delay = math.min(_delay * 2, 30);
  }

  void succeeded() {
    _waiting = false;
    _timer?.cancel();
    _timer = null;
    _delay = 2;
  }

  void _fire() {
    _timer = null;
    // Hidden: wait for the reach to change instead of polling.
    if (_disposed || !_waiting || !_shown) return;
    _waiting = false;
    _read();
  }

  void _changed() {
    if (_disposed || !_waiting || !_shown) return;
    _timer?.cancel();
    _timer = null;
    _waiting = false;
    _read();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _reach?.changes.removeListener(_changed);
  }
}
