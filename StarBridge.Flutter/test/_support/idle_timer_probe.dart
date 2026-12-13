import 'dart:async';

/// Records actual periodic schedules without exposing widget state for tests.
class IdleTimerProbe {
  final timers = <Duration, List<Timer>>{};
  final calls = <Duration, int>{};

  int active(Duration period) =>
      timers[period]?.where((timer) => timer.isActive).length ?? 0;

  Future<void> run(Future<void> Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createPeriodicTimer: (self, parent, zone, period, callback) {
        final timer = parent.createPeriodicTimer(zone, period, (timer) {
          calls.update(period, (count) => count + 1, ifAbsent: () => 1);
          callback(timer);
        });
        timers.putIfAbsent(period, () => []).add(timer);
        return timer;
      },
    ),
  );
}
