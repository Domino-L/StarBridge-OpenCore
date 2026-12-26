import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import 'game_telemetry_port.dart';
import 'game_telemetry_status.dart';

final class BridgeGameTelemetry implements GameTelemetryPort {
  /// Builds nothing on the wire: the first read of [state] subscribes and
  /// asks the Host, so a composed app that never shows telemetry leaves no
  /// pending request or timeout behind.
  BridgeGameTelemetry(this._session);

  void _start() {
    if (_started || _disposed) return;
    _started = true;
    // A closed session cannot register generation observers or reconnect.
    if (_session.isClosed) return;
    _events = _session.events
        .where(
          (event) =>
              event.name == 'gameTelemetry.changed' ||
              event.name == 'gameTelemetry.readings',
        )
        .listen((event) {
          if (_disposed ||
              event.sessionGeneration != _session.activeGeneration) {
            return;
          }
          try {
            if (event.name == 'gameTelemetry.readings') {
              if (!_visible) return;
              final value = GameTelemetryReadings.parse(event.payload);
              trend.append(value);
              _readings.value = value;
              return;
            }
            final next = parse(event.payload);
            _revision++;
            _state.value = next;
          } on FormatException {
            // Ignore incompatible events without logging the wire payload.
          }
        });
    _unsubscribe = _session.observeGenerationChanges((_, _) {
      _revision++;
      _visible = false;
      _readings.value = null;
      trend.clear();
      // Device settings outlive the account: signing in or out must not make
      // telemetry achievements vanish and return while the Host answers.
      final last = _state.value;
      _state.value = GameTelemetryState(
        achievementsByTelemetry: last.achievementsByTelemetry,
        inGameHint: last.inGameHint,
        gameTelemetryKnownOn: last.gameTelemetryKnownOn,
      );
      unawaited(_read());
    });
    unawaited(_read());
  }

  final BridgeClientSession _session;
  final _state = ValueNotifier(const GameTelemetryState());
  StreamSubscription<void>? _events;
  VoidCallback? _unsubscribe;
  bool _disposed = false;
  bool _started = false;
  int _revision = 0;

  @override
  ValueListenable<GameTelemetryState> get state {
    _start();
    return _state;
  }

  bool _visible = false;
  final _readings = ValueNotifier<GameTelemetryReadings?>(null);
  @override
  ValueListenable<GameTelemetryReadings?> get readings => _readings;
  @override
  final trend = TelemetryTrend();

  @override
  Future<void> setReadingsVisible(bool value) async {
    if (_disposed || _session.isClosed) return;
    // The panel can open before anything read [state]: subscribe first so
    // readings events are heard.
    _start();
    _visible = value;
    if (!value) _readings.value = null;
    final generation = _session.activeGeneration;
    try {
      await _request('gameTelemetry.setReadingsVisible', value);
    } on Exception {
      if (generation == _session.activeGeneration && value) _visible = false;
      rethrow;
    }
  }

  Future<void> _read() async {
    try {
      await _request('gameTelemetry.getStatus');
    } on Exception {
      // An older Host may lack this capability. The next event can recover.
    }
  }

  Future<void> _request(String name, [bool? value]) async {
    final revision = _revision;
    final response = await _session.request(
      name,
      payload: {'schemaVersion': 1, 'value': ?value},
    );
    final next = parse(response.payload);
    if (!_disposed && revision == _revision) _state.value = next;
  }

  @override
  Future<void> dismissHomeNotice() =>
      _request('gameTelemetry.setHomeTelemetryNoticeDismissed', true);

  @override
  Future<void> setAchievementsByTelemetry(bool value) =>
      _request('gameTelemetry.setAchievementsByTelemetry', value);

  @override
  Future<void> setInGameHint(bool value) =>
      _request('gameTelemetry.setInGameHint', value);

  void dispose() {
    if (_visible && !_session.isClosed) {
      unawaited(setReadingsVisible(false).catchError((Object _) {}));
    }
    _disposed = true;
    _readings.dispose();
    trend.clear();
    _unsubscribe?.call();
    unawaited(_events?.cancel());
    _state.dispose();
  }

  static GameTelemetryState parse(Map<String, Object?> p) {
    const keys = {
      'schemaVersion',
      'status',
      'unreadableSince',
      'achievementsByTelemetry',
      'inGameHint',
      'showHomeNotice',
      'gameTelemetryKnownOn',
    };
    const invalid = FormatException('Invalid game telemetry status.');
    if (p.length != keys.length ||
        !p.keys.toSet().containsAll(keys) ||
        p['schemaVersion'] is! int ||
        p['schemaVersion'] != 1 ||
        p['achievementsByTelemetry'] is! bool ||
        p['inGameHint'] is! bool ||
        p['showHomeNotice'] is! bool ||
        p['gameTelemetryKnownOn'] is! bool) {
      throw invalid;
    }
    final status = switch (p['status']) {
      'gameNotRunning' => GameTelemetryStatus.gameNotRunning,
      'serviceOff' || 'noPassphrase' => GameTelemetryStatus.serviceOff,
      'passphraseRejected' => GameTelemetryStatus.passphraseChanged,
      'connecting' => GameTelemetryStatus.connecting,
      'connected' => GameTelemetryStatus.connected,
      'stale' || 'unavailable' => GameTelemetryStatus.stale,
      _ => throw invalid,
    };
    final since = p['unreadableSince'];
    final readableOrStopped =
        status == GameTelemetryStatus.connected ||
        status == GameTelemetryStatus.gameNotRunning;
    if (readableOrStopped != (since == null) ||
        readableOrStopped && p['showHomeNotice'] == true ||
        since != null && (since is! String || !_utc(since))) {
      throw invalid;
    }
    return GameTelemetryState(
      status: status,
      achievementsByTelemetry: p['achievementsByTelemetry'] as bool,
      inGameHint: p['inGameHint'] as bool,
      showHomeNotice: p['showHomeNotice'] as bool,
      gameTelemetryKnownOn: p['gameTelemetryKnownOn'] as bool,
    );
  }

  static bool _utc(String value) {
    if (!RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,7})?Z$')
        .hasMatch(value)) {
      return false;
    }
    final date = DateTime.tryParse(value);
    return date != null &&
        date.isUtc &&
        date.toIso8601String().startsWith(value.substring(0, 19));
  }
}
