import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/game_log/game_log_controller.dart';
import 'package:starbridge_flutter/features/game_log/game_recognition_notice.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_controller.dart';

const _refused = GameplayTimeView(error: 'identityUnconfirmed');
const _playtimePaused = GameRecognitionNotice(
  kind: GameRecognitionNoticeKind.playtimePaused,
  reason: GameRecognitionNoticeReason.playtimeIdentity,
);

const _readError = GameLogView(visible: true, error: 'synthetic.readError');
const _mismatch = GameLogView(visible: true, match: 'mismatch');
const _healthy = GameLogView(visible: true);
const _pausedReadError = GameRecognitionNotice(
  kind: GameRecognitionNoticeKind.paused,
  reason: GameRecognitionNoticeReason.readError,
);
const _pausedMismatch = GameRecognitionNotice(
  kind: GameRecognitionNoticeKind.paused,
  reason: GameRecognitionNoticeReason.handleMismatch,
);

GameLogView _pending({
  String? blocked = 'handleChanged',
  bool visible = true,
  bool enabled = true,
  bool? confirmed = false,
  String? path,
  String? error,
  String match = 'unknown',
}) => GameLogView(
  visible: visible,
  enabled: enabled,
  localIdentityConfirmed: confirmed,
  localIdentityBlocked: blocked,
  path: path,
  error: error,
  match: match,
);

void main() {
  test('playtime refusal waits one minute and clears on recovery or sign-out', () {
    _withMonitor((time, h) {
      h.playtime.value = _refused;
      time.elapse(const Duration(seconds: 59));
      expect(h.monitor.value, isNull);
      time.elapse(const Duration(seconds: 1));
      expect(h.monitor.value, _playtimePaused);
      h.playtime.value = const GameplayTimeView();
      expect(h.monitor.value, isNull);
      h.playtime.value = _refused;
      time.elapse(const Duration(seconds: 30));
      h.signedIn.value = false;
      time.elapse(const Duration(minutes: 2));
      expect(h.monitor.value, isNull);
      expect(time.pendingTimers, isEmpty);
      h.signedIn.value = true;
      time.elapse(const Duration(minutes: 1));
      expect(h.monitor.value, _playtimePaused);
      h.signedIn.value = false;
      expect(h.monitor.value, isNull);
    });
  });

  test('log read error and mismatch take precedence over playtime', () {
    _withMonitor((time, h) {
      h.playtime.value = _refused;
      time.elapse(const Duration(minutes: 1));
      expect(h.monitor.value, _pausedReadError);
      h.log.value = _mismatch;
      expect(h.monitor.value, _pausedMismatch);
      h.log.value = _healthy;
      expect(h.monitor.value, _playtimePaused);
    }, initial: _readError);
  });

  test('resolving the log owner never starts the delay', () {
    _withMonitor((time, h) {
      for (final error in ['ownerPending', 'accountChanged']) {
        h.log.value = GameLogView(visible: true, error: error);
        time.elapse(const Duration(minutes: 2));
        expect(h.monitor.value, isNull);
        expect(time.pendingTimers, isEmpty);
      }
    });
  });

  test('playtime owner and connection transitions stay quiet', () {
    _withMonitor((time, h) {
      for (final view in const [
        GameplayTimeView(error: 'gameplay.ownerPending'),
        GameplayTimeView(error: 'accountChanged'),
        GameplayTimeView(error: 'unavailable'),
        GameplayTimeView(error: 'identityUnconfirmed', pauseReason: 'connection'),
        GameplayTimeView(
          error: 'identityUnconfirmed',
          pauseReason: 'connectionPaused',
        ),
      ]) {
        h.playtime.value = _refused;
        time.elapse(const Duration(seconds: 30));
        h.playtime.value = view;
        time.elapse(const Duration(minutes: 2));
        expect(h.monitor.value, isNull);
        expect(time.pendingTimers, isEmpty);
      }
    });
  });

  test('signed-in read error waits for the full default delay', () {
    _withMonitor((time, h) {
      expect(time.pendingTimers, hasLength(1));
      time.elapse(const Duration(seconds: 59));
      expect(h.monitor.value, isNull);
      time.elapse(const Duration(seconds: 1));
      expect(h.monitor.value, _pausedReadError);
      expect(time.pendingTimers, isEmpty);
    }, initial: _readError);
  });

  test('signed-in mismatch becomes paused handleMismatch', () {
    _withMonitor((time, h) {
      time.elapse(const Duration(seconds: 59));
      expect(h.monitor.value, isNull);
      time.elapse(const Duration(seconds: 1));
      expect(h.monitor.value, _pausedMismatch);
    }, initial: _mismatch);
  });

  test('recovery resets the delay before a new read error', () {
    _withMonitor((time, h) {
      time.elapse(const Duration(seconds: 30));
      h.log.value = _healthy;
      expect(time.pendingTimers, isEmpty);
      time.elapse(const Duration(seconds: 10));
      h.log.value = _readError;
      time.elapse(const Duration(seconds: 59));
      expect(h.monitor.value, isNull);
      time.elapse(const Duration(seconds: 1));
      expect(h.monitor.value, _pausedReadError);
    }, initial: _readError);
  });

  test('clearing a displayed read error clears paused immediately', () {
    _withMonitor((time, h) {
      time.elapse(const Duration(minutes: 1));
      expect(h.monitor.value, _pausedReadError);
      h.log.value = _healthy;
      expect(h.monitor.value, isNull);
      expect(time.pendingTimers, isEmpty);
    }, initial: _readError);
  });

  test('signing out clears displayed paused immediately', () {
    _withMonitor((time, h) {
      time.elapse(const Duration(minutes: 1));
      expect(h.monitor.value, _pausedReadError);
      h.signedIn.value = false;
      expect(h.monitor.value, isNull);
      expect(time.pendingTimers, isEmpty);
    }, initial: _readError);
  });

  test('reason switches preserve the timer and update displayed paused', () {
    _withMonitor((time, h) {
      final timer = time.pendingTimers.single;
      time.elapse(const Duration(seconds: 30));
      h.log.value = _mismatch;
      expect(time.pendingTimers.single, same(timer));
      time.elapse(const Duration(seconds: 10));
      h.log.value = _readError;
      expect(time.pendingTimers.single, same(timer));
      time.elapse(const Duration(seconds: 10));
      h.log.value = _mismatch;
      expect(time.pendingTimers.single, same(timer));
      time.elapse(const Duration(seconds: 9));
      expect(h.monitor.value, isNull);
      time.elapse(const Duration(seconds: 1));
      expect(h.monitor.value, _pausedMismatch);
      h.log.value = _readError;
      expect(h.monitor.value, _pausedReadError);
      h.log.value = _mismatch;
      expect(h.monitor.value, _pausedMismatch);
      expect(time.pendingTimers, isEmpty);
    }, initial: _readError);
  });

  for (final reason in [
    GameRecognitionNoticeReason.handleChanged,
    GameRecognitionNoticeReason.confirmRequired,
  ]) {
    test('signed-out pending ${reason.name} is immediate', () {
      _withMonitor(
        (time, h) {
          expect(
            h.monitor.value,
            GameRecognitionNotice(
              kind: GameRecognitionNoticeKind.confirmHandle,
              reason: reason,
            ),
          );
          expect(time.pendingTimers, isEmpty);
        },
        initial: _pending(blocked: reason.name),
        signedIn: false,
      );
    });
  }

  final suppressed = <String, GameLogView>{
    'automatic confirmation still waiting': _pending(blocked: null),
    'unknown blocked reason': _pending(blocked: 'unknown'),
    'already confirmed': _pending(confirmed: true),
    'confirmation state unknown': _pending(confirmed: null),
    'reading disabled': _pending(enabled: false),
    'path selected': _pending(path: 'C:/synthetic/Game.log'),
    'not visible': _pending(visible: false),
    'handle mismatch': _pending(match: 'mismatch'),
  };
  for (final entry in suppressed.entries) {
    test('signed-out ${entry.key} has no notice or timer', () {
      _withMonitor(
        (time, h) {
          expect(h.monitor.value, isNull);
          expect(time.pendingTimers, isEmpty);
          time.elapse(const Duration(minutes: 2));
          expect(h.monitor.value, isNull);
        },
        initial: entry.value,
        signedIn: false,
      );
    });
  }

  test('signed-out read error never produces a top bar notice', () {
    _withMonitor(
      (time, h) {
        time.elapse(const Duration(minutes: 2));
        expect(h.monitor.value, isNull);
        h.log.value = _pending(error: 'synthetic.readError');
        time.elapse(const Duration(minutes: 2));
        expect(h.monitor.value, isNull);
        expect(time.pendingTimers, isEmpty);
      },
      initial: _readError,
      signedIn: false,
    );
  });

  test('dispose cancels timer and removes all three input listeners', () {
    _withMonitor((time, h) {
      expect(h.log.listenerCount, 1);
      expect(h.signedIn.listenerCount, 1);
      expect(h.playtime.listenerCount, 1);
      expect(time.pendingTimers, hasLength(1));
      var notifications = 0;
      h.monitor.addListener(() => notifications++);
      h.disposeMonitor();
      expect(time.pendingTimers, isEmpty);
      expect(h.log.listenerCount, 0);
      expect(h.signedIn.listenerCount, 0);
      expect(h.playtime.listenerCount, 0);
      h.log.value = _mismatch;
      h.signedIn.value = false;
      time.elapse(const Duration(minutes: 2));
      expect(notifications, 0);
      expect(time.pendingTimers, isEmpty);
    }, initial: _readError);
  });

  test('equal notice values do not notify again', () {
    _withMonitor((time, h) {
      var notifications = 0;
      h.monitor.addListener(() => notifications++);
      h.log.value = _readError;
      h.log.value = const GameLogView(visible: true, error: 'synthetic.other');
      expect(notifications, 0);
      expect(time.pendingTimers, hasLength(1));
      time.elapse(const Duration(minutes: 1));
      expect(notifications, 1);
      h.log.value = _readError;
      expect(notifications, 1);
      h.log.value = _mismatch;
      expect(notifications, 2);
      h.log.value = const GameLogView(visible: true, match: 'mismatch');
      expect(notifications, 2);
      h.log.value = _healthy;
      expect(notifications, 3);
      h.log.value = const GameLogView();
      expect(notifications, 3);
      h.signedIn.value = false;
      h.log.value = _pending();
      expect(notifications, 4);
      h.log.value = _pending();
      expect(notifications, 4);
    });
  });

  test('notice equality and hashCode include kind and reason', () {
    final equal = GameRecognitionNotice(
      kind: GameRecognitionNoticeKind.paused,
      reason: GameRecognitionNoticeReason.readError,
    );
    expect(equal, _pausedReadError);
    expect(equal.hashCode, _pausedReadError.hashCode);
    expect(equal, isNot(_pausedMismatch));
    expect(
      equal,
      isNot(
        const GameRecognitionNotice(
          kind: GameRecognitionNoticeKind.confirmHandle,
          reason: GameRecognitionNoticeReason.readError,
        ),
      ),
    );
    expect(equal == Object(), isFalse);
  });

  test('custom pauseDelay is honored', () {
    _withMonitor(
      (time, h) {
        time.elapse(const Duration(seconds: 4));
        expect(h.monitor.value, isNull);
        time.elapse(const Duration(seconds: 1));
        expect(h.monitor.value, _pausedReadError);
      },
      initial: _readError,
      pauseDelay: const Duration(seconds: 5),
    );
  });

  for (final transition in ['hidden', 'mismatch resolved', 'signed out']) {
    test('$transition cancels waiting and clears displayed paused', () {
      _withMonitor((time, h) {
        void endAttention() {
          if (transition == 'signed out') {
            h.signedIn.value = false;
          } else {
            h.log.value = transition == 'hidden'
                ? const GameLogView(match: 'mismatch')
                : _healthy;
          }
        }

        time.elapse(const Duration(seconds: 30));
        endAttention();
        expect(h.monitor.value, isNull);
        expect(time.pendingTimers, isEmpty);
        h.log.value = _mismatch;
        h.signedIn.value = true;
        time.elapse(const Duration(seconds: 59));
        expect(h.monitor.value, isNull);
        time.elapse(const Duration(seconds: 1));
        expect(h.monitor.value, _pausedMismatch);
        endAttention();
        expect(h.monitor.value, isNull);
        expect(time.pendingTimers, isEmpty);
      }, initial: _mismatch);
    });
  }

  test('signed-in state suppresses local confirmation and error wins', () {
    _withMonitor((time, h) {
      expect(h.monitor.value, isNull);
      expect(time.pendingTimers, isEmpty);
      h.log.value = _pending(error: 'synthetic.readError', match: 'mismatch');
      time.elapse(const Duration(minutes: 1));
      expect(h.monitor.value, _pausedReadError);
      h.log.value = _pending();
      expect(h.monitor.value, isNull);
      h.signedIn.value = false;
      expect(h.monitor.value?.kind, GameRecognitionNoticeKind.confirmHandle);
      h.log.value = _pending(enabled: false);
      expect(h.monitor.value, isNull);
    }, initial: _pending());
  });
}

void _withMonitor(
  void Function(FakeAsync time, _Harness harness) body, {
  GameLogView initial = _healthy,
  bool signedIn = true,
  Duration pauseDelay = const Duration(minutes: 1),
}) {
  fakeAsync((time) {
    final harness = _Harness(initial, signedIn, pauseDelay);
    try {
      body(time, harness);
    } finally {
      harness.disposeMonitor();
      harness.log.dispose();
      harness.playtime.dispose();
      harness.signedIn.dispose();
    }
    expect(time.pendingTimers, isEmpty);
  });
}

final class _Harness {
  _Harness(GameLogView initial, bool initiallySignedIn, Duration delay)
    : log = _CountingValue(initial),
      signedIn = _CountingValue(initiallySignedIn) {
    monitor = GameRecognitionNoticeMonitor(
      gameLog: log,
      gameplayTime: playtime,
      signedIn: signedIn,
      pauseDelay: delay,
    );
  }

  final _CountingValue<GameLogView> log;
  final playtime = _CountingValue(const GameplayTimeView());
  final _CountingValue<bool> signedIn;
  late final GameRecognitionNoticeMonitor monitor;
  bool _disposed = false;

  void disposeMonitor() {
    if (_disposed) return;
    _disposed = true;
    monitor.dispose();
  }
}

final class _CountingValue<T> extends ValueNotifier<T> {
  _CountingValue(super.value);

  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    listenerCount++;
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    listenerCount--;
  }
}
