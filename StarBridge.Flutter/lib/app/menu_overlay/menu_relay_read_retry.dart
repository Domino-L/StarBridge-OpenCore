import 'dart:async';

import 'menu_page_relay.dart';

/// One-shot read recovery owned by a verified menu page, never by a widget.
final class MenuRelayReadRetry {
  MenuRelayReadRetry(this.relay, {required this.needed, required this.retry}) {
    _opening = relay.opening;
    _context = relay.contextRevision;
    relay.addListener(_relayChanged);
  }

  final MenuPageRelay relay;
  final bool Function() needed;
  final Future<void> Function() retry;
  static const _seconds = [2, 4, 8, 16, 30];
  Timer? _timer;
  int _step = 0, _revision = 0;
  late int _opening, _context;
  bool _visible = false, _disposed = false, _running = false;

  bool get pending => _timer != null;

  void setVisible(bool value) {
    if (_visible != value) {
      _visible = value;
      if (!value) reset();
    }
    sync();
  }

  bool Function() captureScope() {
    final revision = _revision;
    final opening = relay.opening, context = relay.contextRevision;
    return () =>
        !_disposed &&
        _visible &&
        relay.active &&
        relay.allowsOnlineTraffic &&
        revision == _revision &&
        opening == relay.opening &&
        context == relay.contextRevision;
  }

  void reset() {
    _revision++;
    _timer?.cancel();
    _timer = null;
    _step = 0;
  }

  void _relayChanged() {
    if (_opening != relay.opening || _context != relay.contextRevision) {
      _opening = relay.opening;
      _context = relay.contextRevision;
      reset();
      return;
    }
    if (!relay.active) reset();
    sync();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _step = 0;
  }

  void sync() {
    if (_disposed) return;
    if (!_visible || !relay.active || !relay.allowsOnlineTraffic) {
      reset();
      return;
    }
    // A request may publish loading before its future completes. Keep the
    // backoff step through that interval, and reset only on a settled success.
    if (_running) return;
    if (!needed()) {
      _cancel();
      return;
    }
    // The relay's next online change calls sync again after an offline reset.
    if (_timer != null) return;
    final current = captureScope();
    _timer = Timer(Duration(seconds: _seconds[_step]), () async {
      _timer = null;
      if (!current()) return;
      if (!relay.allowsOnlineTraffic) return;
      if (_step < _seconds.length - 1) _step++;
      _running = true;
      try {
        await retry();
      } finally {
        _running = false;
        sync();
      }
    });
  }

  void dispose() {
    _disposed = true;
    reset();
    relay.removeListener(_relayChanged);
  }
}
