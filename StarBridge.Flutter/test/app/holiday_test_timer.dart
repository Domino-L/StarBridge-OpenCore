import 'dart:async';

final class HolidayTestTimer implements Timer {
  HolidayTestTimer([this.callback]);
  final void Function()? callback;
  bool _active = true;
  int _tick = 0;
  @override
  bool get isActive => _active;
  @override
  int get tick => _tick;
  void fire() {
    if (!_active) return;
    _active = false;
    _tick++;
    callback?.call();
  }

  @override
  void cancel() => _active = false;
}
