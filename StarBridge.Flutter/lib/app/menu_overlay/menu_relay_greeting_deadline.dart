import 'dart:async';

/// One budget per menu opening and session generation, independent of holders.
/// Production uses monotonic elapsed time; tests may supply fake elapsed time.
final class MenuGreetingDeadline {
  MenuGreetingDeadline(this.limit, Duration Function()? elapsed) {
    final watch = Stopwatch()..start();
    _elapsed = elapsed ?? (() => watch.elapsed);
  }

  final Duration limit;
  late final Duration Function() _elapsed;
  Duration? _due;
  Timer? _timer;
  bool _stopped = false;
  bool _answered = false;

  bool get stopped =>
      _stopped || (!_answered && _due != null && _elapsed() >= _due!);

  // A connected page must not turn into "stopped" just because it stays open.
  // A later greeting still reuses the original budget, rather than resetting it.
  void accepted() => _answered = true;

  // A new greeting after the client answered is a new, independent attempt with
  // its own budget (laptop review P2: a setting changed >5 min after a recovered
  // retry was dropped). Unanswered greetings keep sharing the original deadline.
  void resume() {
    if (_answered) reset();
  }

  // Called immediately before dispatching the first automatic retry.
  void start() => _due ??= _elapsed() + limit;

  void arm(void Function() stop) {
    cancelTimer();
    if (_due != null) _timer = Timer(_due! - _elapsed(), stop);
  }

  void cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void stop() {
    _stopped = true;
    cancelTimer();
  }

  void reset() {
    cancelTimer();
    _due = null;
    _stopped = false;
    _answered = false;
  }
}
