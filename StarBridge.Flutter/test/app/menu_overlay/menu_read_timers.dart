import 'dart:async';

/// Observes actual timers without replacing Flutter's fake-time scheduling.
final class MenuReadTimers {
  final entries = <({Duration delay, Timer timer})>[];

  late final zone = ZoneSpecification(
    createTimer: (self, parent, zone, delay, callback) {
      final timer = parent.createTimer(zone, delay, callback);
      entries.add((delay: delay, timer: timer));
      return timer;
    },
    createPeriodicTimer: (self, parent, zone, delay, callback) {
      final timer = parent.createPeriodicTimer(zone, delay, callback);
      entries.add((delay: delay, timer: timer));
      return timer;
    },
  );

  List<Timer> activeBetween(Duration min, Duration max) => [
    for (final entry in entries)
      if (entry.timer.isActive && entry.delay >= min && entry.delay <= max)
        entry.timer,
  ];
}
