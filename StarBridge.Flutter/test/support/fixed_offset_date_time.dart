/// Test-only DateTime carrying a civil date and a real UTC instant in an
/// injected fixed-offset zone, independent of the machine running the test.
final class FixedOffsetDateTime implements DateTime {
  FixedOffsetDateTime.fromInstant(DateTime instant, this.timeZoneOffset)
    : _instant = instant.toUtc(),
      _wall = instant.toUtc().add(timeZoneOffset);

  final DateTime _instant;
  final DateTime _wall;
  @override
  final Duration timeZoneOffset;
  @override
  String get timeZoneName => 'test UTC${timeZoneOffset.inHours}';
  @override
  bool get isUtc => false;
  @override
  int get year => _wall.year;
  @override
  int get month => _wall.month;
  @override
  int get day => _wall.day;
  @override
  int get hour => _wall.hour;
  @override
  int get minute => _wall.minute;
  @override
  int get second => _wall.second;
  @override
  int get millisecond => _wall.millisecond;
  @override
  int get microsecond => _wall.microsecond;
  @override
  int get weekday => _wall.weekday;
  @override
  int get millisecondsSinceEpoch => _instant.millisecondsSinceEpoch;
  @override
  int get microsecondsSinceEpoch => _instant.microsecondsSinceEpoch;
  @override
  DateTime toUtc() => _instant;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
