import 'dart:async';
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/widgets.dart';

import '../../design_system/appearance/holiday_calendar.dart';

/// A single local-midnight alarm. Resume/focus re-reads the system clock and
/// time zone; no periodic work is needed while the window is hidden.
final class HolidayBoundaryClock extends ChangeNotifier
    with WidgetsBindingObserver {
  HolidayBoundaryClock({
    HolidayCalendar? calendar,
    this.trackCountdown = false,
    DateTime Function()? now,
    Timer Function(Duration, void Function())? schedule,
  }) : _calendar = calendar ?? BuiltInHolidayCalendar(),
       _now = now ?? DateTime.now,
       _schedule = schedule ?? Timer.new {
    WidgetsBinding.instance.addObserver(this);
    rearm();
  }

  final HolidayCalendar _calendar;
  final bool trackCountdown;
  HolidayCountdown? get countdown => _calendar.countdown(_now());
  final DateTime Function() _now;
  final Timer Function(Duration, void Function()) _schedule;
  Timer? _timer;
  bool _disposed = false;
  DateTime? nextCheck;

  void rearm() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = null;
    if (_calendar.themes.isEmpty) {
      nextCheck = null;
      return;
    }
    final now = _now();
    final boundary = trackCountdown
        ? _calendar.nextCountdownChange(now)
        : _calendar.nextChangeAfter(now);
    nextCheck = boundary;
    _timer = _schedule(boundary.difference(now), wake);
  }

  void wake() {
    if (_disposed) return;
    rearm();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) wake();
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.state == ViewFocusState.focused) wake();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class HolidayCountdownScope extends InheritedNotifier<HolidayBoundaryClock> {
  const HolidayCountdownScope({
    required super.notifier,
    required super.child,
    super.key,
  });

  static HolidayCountdown? of(BuildContext context, DateTime? override) {
    final clock = context
        .dependOnInheritedWidgetOfExactType<HolidayCountdownScope>()
        ?.notifier;
    if (override == null && clock != null) return clock.countdown;
    return BuiltInHolidayCalendar().countdown(override ?? DateTime.now());
  }
}
