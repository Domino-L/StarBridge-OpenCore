/// What the Host reports about the game's local telemetry (read only, this PC only).
enum GameTelemetryStatus {
  gameNotRunning,
  serviceOff,
  passphraseChanged,
  connecting,
  connected,
  stale,
}
