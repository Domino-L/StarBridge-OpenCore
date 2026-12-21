import 'dart:async';

import 'package:flutter/foundation.dart';

import '../local_records_port.dart';
import 'journal_models.dart';
import 'journal_port.dart';

/// Starts hidden. Bind the page's effective visibility with [setVisible].
final class JournalController extends ChangeNotifier {
  JournalController(this.port, {DateTime Function()? now})
    : _now = now ?? DateTime.now,
      _generation = port.generation {
    _selected = _thisMonth();
    _ownerChanges = port.ownerChanges.listen((_) => _ownerChanged());
  }

  final JournalPort port;
  final DateTime Function() _now;
  final _month = _Slot<JournalMonth>();
  final _history = _Slot<JournalHistory>();
  late final StreamSubscription<void> _ownerChanges;
  late DateTime _selected;
  int _generation;
  bool _followCurrent = true;
  bool _historyRequested = false;
  bool _visible = false;
  bool _disposed = false;

  DateTime get selectedMonth => _selected;
  JournalResult<JournalMonth>? get month => _month.result;
  JournalResult<JournalHistory>? get history => _history.result;
  bool get loadingMonth => _month.read != null;
  bool get loadingHistory => _history.read != null;
  bool get visible => _visible;

  DateTime _thisMonth() {
    final today = _now();
    return DateTime(today.year, today.month);
  }

  Future<void> setVisible(bool visible) async {
    if (_disposed || _visible == visible) return;
    _visible = visible;
    if (!visible) {
      // Keep what is on screen: losing window focus must not blank the page
      // or send it back to the top. Only the reads in flight stop.
      _month.cancel();
      _history.cancel();
      notifyListeners();
      return;
    }
    if (_generation != port.generation) _resetOwner();
    await _reload();
  }

  Future<void> _reload() async {
    await Future.wait([load(), if (_historyRequested) loadHistory()]);
  }

  Future<void> previousMonth() =>
      selectMonth(DateTime(_selected.year, _selected.month - 1));

  Future<void> nextMonth() =>
      selectMonth(DateTime(_selected.year, _selected.month + 1));

  Future<void> currentMonth() => selectMonth(_thisMonth());

  Future<void> selectMonth(DateTime month) async {
    if (!_visible || _disposed || month.year < 1 || month.year > 9999) return;
    _selected = DateTime(month.year, month.month);
    _followCurrent = _selected == _thisMonth();
    await load();
  }

  Future<void> load() async {
    if (!_visible || _disposed) return;
    if (_followCurrent) _selected = _thisMonth();
    final selected = _selected;
    await _load(
      _month,
      selected,
      (read) => port.month(month: selected, read: read),
    );
  }

  /// History is independent of the selected month. Re-read it on resume
  /// only once it has actually been requested.
  Future<void> loadHistory() async {
    if (!_visible || _disposed) return;
    _historyRequested = true;
    await _load(_history, null, (read) => port.history(read: read));
  }

  Future<void> _load<T>(
    _Slot<T> slot,
    Object? subject,
    Future<JournalResult<T>> Function(JournalRead) fetch,
  ) async {
    if (_generation != port.generation) {
      _ownerChanged();
      return;
    }
    // A re-read of the same subject happens behind what is already shown.
    slot.cancel();
    if (slot.subject != subject || slot.result?.data == null) {
      slot.result = null;
    }
    slot.subject = subject;
    final read = slot.read = JournalRead();
    notifyListeners();
    if (read.cancelled) return;

    JournalResult<T> result;
    try {
      result = await fetch(read);
    } on Object {
      result = JournalResult<T>.unavailable();
    }
    if (read.cancelled) return;
    if (_generation != port.generation) {
      _ownerChanged();
      return;
    }
    if (result.restriction case final restriction?) {
      _clear();
      _month.result = restriction;
      if (_historyRequested) _history.result = restriction;
    } else {
      slot.read = null;
      // A background re-read that fails leaves the last good data in place.
      if (result.state != LocalRecordsState.unavailable ||
          slot.result?.data == null) {
        slot.result = result;
      }
    }
    notifyListeners();
  }

  void _clear() {
    _month.clear();
    _history.clear();
  }

  void _resetOwner() {
    _clear();
    _generation = port.generation;
    _followCurrent = true;
    _selected = _thisMonth();
  }

  void _ownerChanged() {
    if (_disposed) return;
    // The same account announcing itself again is a refresh, not a new owner.
    if (_generation != port.generation) _resetOwner();
    if (_visible) {
      unawaited(_reload());
    } else {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _visible = false;
    _clear();
    unawaited(_ownerChanges.cancel());
    super.dispose();
  }
}

/// Each new read cancels the preceding one even when the month is unchanged.
final class _Slot<T> {
  JournalRead? read;
  JournalResult<T>? result;

  Object? subject;

  void cancel() {
    read?.cancel();
    read = null;
  }

  void clear() {
    cancel();
    result = null;
  }
}
