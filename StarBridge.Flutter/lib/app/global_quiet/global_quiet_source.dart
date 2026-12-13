import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';

enum GlobalQuietReason { manual, schedule }

const _fallbackGlobalQuietDuration = GlobalQuietDuration.preset('hours1');

final class GlobalQuietDuration {
  const GlobalQuietDuration.preset(this.kind)
    : minutes = null,
      time = null,
      day = null;
  const GlobalQuietDuration.minutes(this.minutes)
    : kind = 'minutes',
      time = null,
      day = null;
  const GlobalQuietDuration.until({required this.time, required this.day})
    : kind = 'until',
      minutes = null;

  factory GlobalQuietDuration._fromWire(Map wire) => switch (wire['kind']) {
    'minutes' => GlobalQuietDuration.minutes(wire['minutes'] as int),
    'until' => GlobalQuietDuration.until(
      time: wire['time'] as String,
      day: wire['day'] as String,
    ),
    final String kind => GlobalQuietDuration.preset(kind),
    _ => throw const FormatException('Invalid global quiet duration'),
  };

  final String kind;
  final int? minutes;
  final String? time, day;

  Map<String, Object?> toWire() => {
    'kind': kind,
    if (minutes != null) 'minutes': minutes,
    if (time != null) 'time': time,
    if (day != null) 'day': day,
  };
}

final class GlobalQuietSchedule {
  GlobalQuietSchedule({
    required this.id,
    required this.start,
    required this.end,
    required Iterable<int> days,
  }) : days = List.unmodifiable(days);

  factory GlobalQuietSchedule._fromWire(Map wire) => GlobalQuietSchedule(
    id: wire['id'] as String,
    start: wire['start'] as String,
    end: wire['end'] as String,
    days: (wire['days'] as List).cast<int>(),
  );

  final String id, start, end;
  final List<int> days;

  Map<String, Object?> toWire() => {
    'id': id,
    'start': start,
    'end': end,
    'days': days,
  };
}

final class GlobalQuietState {
  const GlobalQuietState({
    this.active = false,
    this.awaitingInitialEvaluation = false,
    this.reason,
    this.untilUtc,
    this.rallyException = false,
    this.revision = 0,
    this.defaultDuration = _fallbackGlobalQuietDuration,
    this.schedules = const [],
  });

  final bool active, rallyException;
  final bool awaitingInitialEvaluation;
  bool get blocksStartupAttention => active || awaitingInitialEvaluation;
  final GlobalQuietReason? reason;
  final DateTime? untilUtc;

  /// Revision of the editable settings in this projection.
  final int revision;
  final GlobalQuietDuration defaultDuration;
  final List<GlobalQuietSchedule> schedules;
  bool get allowsRally => !active || rallyException;
}

/// Device-wide Host state shared by the main engine's presentation surfaces.
final class GlobalQuietSource extends ChangeNotifier
    implements ValueListenable<GlobalQuietState> {
  GlobalQuietSource(
    this._session, {
    DateTime Function()? now,
    Duration Function()? elapsed,
  }) : _now = now ?? DateTime.now,
       _elapsed = elapsed ?? _createElapsedClock() {
    final session = _session;
    if (session == null || session.isClosed) return;
    session.hostCapabilityChanges.addListener(_capabilitiesChanged);
    session.closedChanged.addListener(_closed);
    _removeGeneration = session.observeGenerationChanges((_, _) {
      unawaited(refresh());
    });
    _events = session.events.listen(_onEvent);
    _capabilitiesChanged();
  }

  final BridgeClientSession? _session;
  final DateTime Function() _now;
  final Duration Function() _elapsed;
  static const _postQuietDuration = Duration(seconds: 5);
  Duration? _quietEndedAt;
  Timer? _postQuietExpiry;
  StreamSubscription<BridgeEnvelope>? _events;
  VoidCallback? _removeGeneration;
  Timer? _expiry;
  Timer? _initialDeadline;
  Completer<void>? _initialEvaluation;
  bool _disposed = false;
  bool _readSupported = false;
  int _eventSerial = 0, _capabilityEpoch = 0, _latestRevision = -1;
  int _readSerial = 0, _appliedReadSerial = 0;
  GlobalQuietState _value = const GlobalQuietState();
  Future<void>? get pendingInitialEvaluation => _initialEvaluation?.future;
  @override
  GlobalQuietState get value {
    _checkExpiry(deferNotification: true);
    return _value;
  }

  static Duration Function() _createElapsedClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  bool get postQuietBaselineActive {
    final endedAt = _quietEndedAt;
    if (endedAt == null) return false;
    if (_elapsed() - endedAt < _postQuietDuration) return true;
    _clearPostQuietBaseline();
    return false;
  }

  void _clearPostQuietBaseline() {
    _postQuietExpiry?.cancel();
    _postQuietExpiry = null;
    _quietEndedAt = null;
  }

  void checkExpiry() => _checkExpiry(deferNotification: false);

  void _checkExpiry({required bool deferNotification}) {
    final until = _value.untilUtc;
    if (!_disposed && until != null && !until.isAfter(_now())) {
      _expire(deferNotification: deferNotification);
    }
  }

  bool _supports(String action) =>
      !_disposed &&
      _session?.isClosed == false &&
      _session!.hostCapabilities.contains('notificationDnd.$action');

  bool get available =>
      _supports('read') &&
      _supports('save') &&
      _supports('turnOn') &&
      _supports('turnOff');

  void _capabilitiesChanged() {
    if (_supports('read')) {
      if (!_readSupported) {
        _readSupported = true;
        _initialEvaluation = Completer<void>();
        _initialDeadline = Timer(const Duration(seconds: 3), _releaseInitial);
        _publish(const GlobalQuietState(awaitingInitialEvaluation: true));
      }
      unawaited(refresh());
    } else {
      _closed();
    }
  }

  void _closed() {
    _readSupported = false;
    _capabilityEpoch++;
    _latestRevision = -1;
    _publish(const GlobalQuietState());
  }

  Future<void> refresh() async {
    final epoch = _capabilityEpoch;
    final generation = _session?.activeGeneration;
    try {
      await _request('read');
    } on Object {
      if (!_disposed &&
          epoch == _capabilityEpoch &&
          generation == _session?.activeGeneration) {
        _releaseInitial();
      }
    }
  }

  void _releaseInitial() {
    if (_value.awaitingInitialEvaluation) _publish(const GlobalQuietState());
  }

  Future<void> turnOn([GlobalQuietDuration? duration]) {
    if (duration == null && _value.defaultDuration.kind == 'until') {
      duration = _fallbackGlobalQuietDuration;
    }
    return _request('turnOn', {
      if (duration != null) 'duration': duration.toWire(),
    });
  }

  Future<void> turnOff() => _request('turnOff');

  Future<void> save({
    required int expectedRevision,
    required GlobalQuietDuration defaultDuration,
    required Iterable<GlobalQuietSchedule> schedules,
    required bool rallyException,
  }) => _request('save', {
    'expectedRevision': expectedRevision,
    'defaultDuration': defaultDuration.toWire(),
    'schedules': schedules.map((schedule) => schedule.toWire()).toList(),
    'rallyException': rallyException,
  });

  Future<void> _request(
    String action, [
    Map<String, Object?> fields = const {},
  ]) async {
    if (!_supports('read') || !_supports(action)) return;
    final session = _session!;
    final generation = session.activeGeneration;
    final epoch = _capabilityEpoch;
    final eventSerial = _eventSerial;
    final readSerial = action == 'read' ? ++_readSerial : null;
    final response = await session.request(
      'notificationDnd.$action',
      payload: {'schemaVersion': 1, ...fields},
    );
    if (!_supports('read') ||
        epoch != _capabilityEpoch ||
        generation != session.activeGeneration) {
      return;
    }
    if (readSerial != null &&
        (readSerial <= _appliedReadSerial || eventSerial != _eventSerial)) {
      return;
    }
    final wire = response.payload;
    final revision = wire['revision'];
    if (wire['schemaVersion'] != 1 || revision is! int) {
      if (readSerial != null) _releaseInitial();
      return;
    }
    if (revision < _latestRevision) {
      return;
    }
    final current = wire['current'] as Map;
    final keepEvent =
        _eventSerial != eventSerial && revision == _latestRevision;
    final next = _project(
      keepEvent ? _evaluationWire : current,
      rallyException: keepEvent
          ? _value.rallyException
          : wire['rallyException'] as bool,
      revision: revision,
      defaultDuration: GlobalQuietDuration._fromWire(
        wire['defaultDuration'] as Map,
      ),
      schedules: List.unmodifiable(
        (wire['schedules'] as List).map(
          (item) => GlobalQuietSchedule._fromWire(item as Map),
        ),
      ),
    );
    _latestRevision = revision;
    if (readSerial != null) _appliedReadSerial = readSerial;
    _publish(next);
  }

  Map<String, Object?> get _evaluationWire => {
    'active': _value.active,
    'reason': _value.reason?.name,
    'untilUtc': _value.untilUtc?.toIso8601String(),
  };

  void _onEvent(BridgeEnvelope event) {
    if (event.name != 'notificationDnd.changed' ||
        !_supports('read') ||
        event.sessionGeneration != _session!.activeGeneration) {
      return;
    }
    final wire = event.payload;
    final revision = wire['revision'];
    final exception = wire['rallyException'];
    if (wire['schemaVersion'] != 1 ||
        revision is! int ||
        revision < _latestRevision ||
        exception is! bool) {
      return;
    }
    try {
      final next = _project(
        wire,
        rallyException: exception,
        revision: _value.revision,
        defaultDuration: _value.defaultDuration,
        schedules: _value.schedules,
      );
      final fetchSettings =
          revision > _latestRevision && revision != _value.revision;
      _eventSerial++;
      _latestRevision = revision;
      _publish(next);
      if (fetchSettings) unawaited(refresh());
    } on FormatException {
      // An invalid optional event cannot replace the current projection.
    }
  }

  GlobalQuietState _project(
    Map wire, {
    required bool rallyException,
    required int revision,
    required GlobalQuietDuration defaultDuration,
    required List<GlobalQuietSchedule> schedules,
  }) {
    final flag = wire['active'];
    final reason = switch (wire['reason']) {
      'manual' => GlobalQuietReason.manual,
      'schedule' => GlobalQuietReason.schedule,
      _ => null,
    };
    final rawUntil = wire['untilUtc'];
    final until = rawUntil is String
        ? DateTime.tryParse(rawUntil)?.toUtc()
        : null;
    if (flag is! bool ||
        (flag && reason == null) ||
        (rawUntil != null && until == null)) {
      throw const FormatException('Invalid global quiet evaluation');
    }
    final active = flag && (until == null || until.isAfter(_now()));
    return GlobalQuietState(
      active: active,
      reason: active ? reason : null,
      untilUtc: active ? until : null,
      rallyException: rallyException,
      revision: revision,
      defaultDuration: defaultDuration,
      schedules: schedules,
    );
  }

  void _publish(GlobalQuietState next, {bool deferNotification = false}) {
    if (!next.awaitingInitialEvaluation) _finishInitialEvaluation();
    _expiry?.cancel();
    if (next.untilUtc case final until?) {
      _expiry = Timer(until.difference(_now()), _expire);
    }
    if (next.active != _value.active) {
      _clearPostQuietBaseline();
      if (!next.active) {
        _quietEndedAt = _elapsed();
        _postQuietExpiry = Timer(_postQuietDuration, _clearPostQuietBaseline);
      }
    }
    _value = next;
    if (deferNotification) {
      // A widget can discover expiry while it is building.
      scheduleMicrotask(() {
        if (!_disposed && identical(_value, next)) notifyListeners();
      });
    } else {
      notifyListeners();
    }
  }

  void _finishInitialEvaluation() {
    _initialDeadline?.cancel();
    _initialEvaluation?.complete();
    _initialEvaluation = null;
  }

  void _expire({bool deferNotification = false}) {
    final state = _value;
    final until = state.untilUtc;
    if (until == null) return;
    final remaining = until.difference(_now());
    if (remaining > Duration.zero) {
      _expiry = Timer(remaining, _expire);
      return;
    }
    _eventSerial++;
    _publish(
      GlobalQuietState(
        rallyException: state.rallyException,
        revision: state.revision,
        defaultDuration: state.defaultDuration,
        schedules: state.schedules,
      ),
      deferNotification: deferNotification,
    );
    unawaited(refresh());
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    _clearPostQuietBaseline();
    _finishInitialEvaluation();
    _session?.hostCapabilityChanges.removeListener(_capabilitiesChanged);
    _session?.closedChanged.removeListener(_closed);
    _removeGeneration?.call();
    unawaited(_events?.cancel());
    super.dispose();
  }
}
