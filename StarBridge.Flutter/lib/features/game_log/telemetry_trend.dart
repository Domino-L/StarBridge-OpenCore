import 'game_telemetry_readings.dart';

typedef TelemetrySample = ({
  double? health,
  double? hull,
  double? shieldLevel,
  double? speed,
  double? g,
});

/// Oldest first, one entry per accepted readings event.
final class TelemetryTrend {
  static const capacity = 240;
  final _items = List<TelemetrySample?>.filled(capacity, null);
  int _next = 0;
  int _length = 0;

  int get length => _length;
  TelemetrySample operator [](int index) {
    RangeError.checkValidIndex(index, this, 'index', _length);
    return _items[(_next - _length + index) % capacity]!;
  }

  void append(GameTelemetryReadings value) {
    final ship = value.vehicle;
    _items[_next] = (
      health: value.actor?.health?.current,
      hull: ship?.hull,
      shieldLevel: ship?.shieldLevel,
      speed: ship?.speed,
      g: ship?.gCurrent,
    );
    _next = (_next + 1) % capacity;
    if (_length < capacity) _length++;
  }

  void clear() {
    _items.fillRange(0, capacity, null);
    _next = _length = 0;
  }
}
