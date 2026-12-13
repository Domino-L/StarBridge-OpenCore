import 'package:flutter/foundation.dart';

import 'exec_hangar_port.dart';

/// Device-local tool state lives with the feature, rather than each page visit.
final class CachedExecHangar extends ChangeNotifier
    implements ExecHangarPort, ExecHangarExperiencePort {
  CachedExecHangar(
    this._source, {
    Duration Function()? elapsed,
    DateTime Function()? wallNow,
  }) {
    final clock = Stopwatch()..start();
    _elapsed = elapsed ?? (() => clock.elapsed);
    _wallNow = wallNow ?? DateTime.now;
  }
  final ExecHangarPort _source;
  @override
  Future<ExecHangarSnapshot> preview(
    ExecHangarReminders reminders,
    int minutes,
    bool onlyNext,
  ) => (_source as ExecHangarExperiencePort).preview(
    reminders,
    minutes,
    onlyNext,
  );
  @override
  Future<ExecHangarSnapshot> testReminder() =>
      (_source as ExecHangarExperiencePort).testReminder();
  late final Duration Function() _elapsed;
  late final DateTime Function() _wallNow;
  ExecHangarSnapshot? _snapshot;
  Duration _acceptedElapsed = Duration.zero;
  Duration _readElapsed = Duration.zero;
  DateTime? _acceptedWall;
  Future<ExecHangarSnapshot>? _pending;
  bool _pendingRefresh = false;
  int _epoch = 0;

  ExecHangarSnapshot? get snapshot => _snapshot;
  bool get readFailed => _readFailed;
  bool _readFailed = false;
  Duration get age => _elapsed() - _acceptedElapsed;

  /// Time since the last successful read; polling cadence uses this, while
  /// [age] keeps the countdown anchored to the snapshot's server time.
  Duration get readAge => _elapsed() - _readElapsed;
  bool get fresh =>
      _snapshot != null &&
      readAge < const Duration(minutes: 1) &&
      (_wallNow().difference(_acceptedWall!).inSeconds - readAge.inSeconds)
              .abs() <=
          2;

  void _accept(ExecHangarSnapshot value) {
    // A repeated snapshot is still anchored to the same server time. Resetting
    // its age would rewind the local countdown after every boundary read.
    if (_snapshot?.now != value.now) {
      _acceptedElapsed = _elapsed();
    }
    // Freshness describes the last successful read, independently of how far
    // the snapshot's local clock has advanced.
    _readElapsed = _elapsed();
    _acceptedWall = _wallNow();
    _snapshot = value;
    _readFailed = false;
    notifyListeners();
  }

  @override
  Future<ExecHangarSnapshot> read({bool refresh = false}) {
    if (_pending case final pending?) {
      if (refresh && !_pendingRefresh) {
        return pending.then((_) => read(refresh: true));
      }
      return pending;
    }
    _pendingRefresh = refresh;
    return _pending = _read(_epoch, refresh);
  }

  Future<ExecHangarSnapshot> _read(int epoch, bool refresh) async {
    try {
      final value = await _source.read(refresh: refresh);
      if (epoch == _epoch) _accept(value);
      return _snapshot ?? value;
    } catch (_) {
      if (epoch == _epoch) {
        _readFailed = true;
        notifyListeners();
      }
      rethrow;
    } finally {
      if (epoch == _epoch) _pending = null;
    }
  }

  @override
  Future<ExecHangarSnapshot> save(
    ExecHangarReminders reminders,
    int revision,
  ) async {
    return _mutate(() => _source.save(reminders, revision));
  }

  @override
  Future<ExecHangarSnapshot> monitor(
    ExecHangarAction action,
    int revision, {
    int durationMinutes = 60,
    bool onlyNext = false,
  }) => _mutate(
    () => _source.monitor(
      action,
      revision,
      durationMinutes: durationMinutes,
      onlyNext: onlyNext,
    ),
  );

  Future<ExecHangarSnapshot> _mutate(
    Future<ExecHangarSnapshot> Function() action,
  ) async {
    final epoch = ++_epoch;
    _pending = null;
    final value = await action();
    if (epoch == _epoch) {
      ++_epoch;
      _pending = null;
      _accept(value);
    }
    return value;
  }
}
