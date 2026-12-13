import 'dart:async';

/// Per-log empty-page retry schedule. Uses admitted ticks, never another timer.
class TradeChatPeriodicPages {
  int? _emptyBefore;
  int _ticks = 0;
  bool _newestNext = true;

  List<int?>? next(bool hasGap, int? logBefore) {
    final before = _emptyBefore;
    if (before == null) return null;
    // The remembered empty page belongs to an older state of the log; once
    // the log's own cursor moved, read from where the log is now.
    if (before != logBefore) {
      reset();
      return null;
    }
    if (hasGap) {
      final newest = _newestNext;
      _newestNext = !newest;
      return [newest ? null : before];
    }
    return [(++_ticks).isEven ? before : null];
  }

  bool get paused => _emptyBefore != null;

  void applied(int? before, bool empty) {
    if (before == null) return;
    if (empty) {
      if (_emptyBefore == null) {
        _ticks = 0;
        _newestNext = true;
      }
      _emptyBefore = before;
    } else {
      reset();
    }
  }

  void reset() {
    _emptyBefore = null;
    _ticks = 0;
    _newestNext = true;
  }
}

Timer tradeChatPeriodicTimer({
  required Duration interval,
  required bool Function() active,
  required bool Function() repair,
  required Future<void> Function(int) refresh,
  required int repairLimit,
}) => Timer.periodic(interval, (_) {
  if (active()) unawaited(refresh(repair() ? repairLimit : 1));
});
