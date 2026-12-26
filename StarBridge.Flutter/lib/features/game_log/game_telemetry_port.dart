import 'package:flutter/foundation.dart';

import 'game_telemetry_readings.dart';
import 'game_telemetry_status.dart';
import 'telemetry_trend.dart';

export 'game_telemetry_readings.dart';
export 'telemetry_trend.dart';

abstract interface class GameTelemetryPort {
  ValueListenable<GameTelemetryState> get state;
  ValueListenable<GameTelemetryReadings?> get readings;
  TelemetryTrend get trend;
  Future<void> setReadingsVisible(bool value);
  Future<void> dismissHomeNotice();
  Future<void> setAchievementsByTelemetry(bool value);
  Future<void> setInGameHint(bool value);
}

final class GameTelemetryState {
  const GameTelemetryState({
    this.status = GameTelemetryStatus.gameNotRunning,
    this.showHomeNotice = false,
    this.achievementsByTelemetry = true,
    this.inGameHint = true,
    this.gameTelemetryKnownOn = false,
  });

  final GameTelemetryStatus status;
  final bool showHomeNotice;
  final bool achievementsByTelemetry;
  final bool inGameHint;

  /// The Host has seen the game send telemetry, and not seen it off since.
  final bool gameTelemetryKnownOn;

  /// Whether telemetry achievements can be earned here; false until read.
  bool get judgesAchievements => achievementsByTelemetry && gameTelemetryKnownOn;
}
