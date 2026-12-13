import 'dart:async';

import 'package:flutter/widgets.dart';

import 'marketplace_trades_controller.dart' show marketplaceAppBinding;

/// Hall lists (latest, trending, order browse, item offers) refresh on SCM's
/// market pushes. While the Host has no confirmed market subscription (a
/// refused hall ticket, a dropped socket), the open area is reread quietly
/// every two minutes instead (user feedback 11-23). Only while this window
/// shows the hall and is the active window: the main window and the menu
/// overlay each keep their own copy, and only the one in front pulls.
final class MarketHallFallback with WidgetsBindingObserver {
  MarketHallFallback({required this.refresh, required this.probe, this.interval = defaultInterval});

  static const defaultInterval = Duration(minutes: 2);

  /// Rereads the area the hall shows (the same reads a market push starts).
  final void Function() refresh;

  /// The Host's confirmed market subscription (0 = none), or null if unknown.
  final Future<int?> Function() probe;
  final Duration interval;

  bool _visible = false, _foreground = true, _missed = false, _disposed = false;
  int _connection = 0, _probes = 0, _updates = 0;
  Timer? _timer;
  WidgetsBinding? _lifecycle;

  /// True while the fallback pace runs (hall shown, no confirmed pushes).
  bool get pulling => _timer != null;

  void setVisible(bool value) {
    if (_disposed || _visible == value) return;
    _visible = value;
    if (value) {
      if (marketplaceAppBinding() case final binding?) _attach(binding);
      unawaited(_probe());
    }
    _ensureTimer();
  }

  /// The Host's market subscription changed (an `orderHealth` push).
  void connection(int value) {
    if (_disposed) return;
    _updates++;
    _connection = value;
    _ensureTimer();
  }

  /// The account or session changed: nothing is confirmed for the new one yet.
  void reset() {
    if (_disposed) return;
    _updates++;
    _connection = 0;
    _timer?.cancel();
    _timer = null;
    _missed = false;
    if (_visible) unawaited(_probe());
    _ensureTimer();
  }

  Future<void> _probe() async {
    final serial = ++_probes, updates = _updates;
    int? value;
    try {
      value = await probe();
    } on Object {
      value = null;
    }
    // A push that arrived meanwhile is newer than this answer; an unknown
    // answer (failed read) keeps the fallback, which is the safe side.
    if (_disposed || serial != _probes || updates != _updates || value == null) return;
    _connection = value;
    _ensureTimer();
  }

  void _ensureTimer() {
    if (_disposed || !_visible || _connection > 0) {
      _timer?.cancel();
      _timer = null;
      _missed = false;
      return;
    }
    _timer ??= Timer.periodic(interval, (_) => _tick());
  }

  void _tick() {
    if (_foreground) {
      refresh();
    } else {
      _missed = true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_disposed || foreground == _foreground) return;
    _foreground = foreground;
    // Back in front after a skipped pull: catch up once, then the usual pace.
    if (foreground && _missed && _timer != null) {
      _missed = false;
      refresh();
    }
  }

  void _attach(WidgetsBinding binding) {
    if (identical(_lifecycle, binding)) return;
    _lifecycle?.removeObserver(this);
    _lifecycle = binding;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _lifecycle?.removeObserver(this);
    _lifecycle = null;
  }
}
