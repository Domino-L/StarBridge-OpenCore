import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/daily_sign_bridge.dart';
import '../../platform/bridge/daily_sign_bridge_models.dart';
import 'daily_sign_motion.dart';
import 'daily_sign_wordbook.dart';

enum DailySignPhase {
  hidden,
  loading,
  ready,
  drawing,
  revealing,
  shown,
  failed,
  unavailable,
}

/// Why the last draw did not produce a sign. The phase is back to ready: no
/// draw was used up, and the next tap asks the host again.
enum DailySignDrawError { network, failed }

final class DailySignController extends ChangeNotifier {
  DailySignController({
    required this.bridge,
    required this.accountChanges,
    required this.accountScope,
    this.onDrawCommitted,
    DailySignWordbookStore? words,
    this.retryDelay = const Duration(seconds: 20),
  }) : words = words ?? DailySignWordbookStore() {
    final session = bridge.session;
    accountChanges.addListener(sync);
    session.hostCapabilityChanges.addListener(_capabilitiesChanged);
    session.closedChanged.addListener(_closed);
    _removeGeneration = session.observeGenerationChanges((_, _) => sync());
    sync();
  }

  final DailySignBridge bridge;
  final void Function(DailySignReply reply)? onDrawCommitted;
  final Listenable accountChanges;
  final Object? Function() accountScope;
  final DailySignWordbookStore words;
  final Duration retryDelay;
  final _nickname = ValueNotifier<String?>(null);
  ValueListenable<String?> get nickname => _nickname;

  DailySignPhase phase = DailySignPhase.hidden;
  DailySignDrawError? drawError;

  /// Counts accepted taps, so the strip can start rolling for every draw even
  /// when the reply lands before the next frame.
  int drawCount = 0;
  DailySign? sign;
  DailySignMotion? motion;
  DailySignWordbook _words = DailySignWordbook.empty;
  DailySignShips _ships = DailySignShips.empty;
  DailySignWordbook baseWords = DailySignWordbook.empty;
  DailySignTime? _time;
  final _serverSampleAge = Stopwatch();
  Timer? _resetAlarm, _retryAlarm;
  Object? _scope;
  late final void Function() _removeGeneration;
  int _epoch = 0, _language = 0;
  // _stopped: no more I/O or listeners on the session (session closed or disposed).
  // _disposed: the listenables handed to the home page are released too.
  bool _stopped = false, _disposed = false;
  bool _reading = false, _compactLoading = false;

  /// Whether a reset or retry timer is still armed (tests check none survive a stop).
  @visibleForTesting
  bool get hasArmedTimers =>
      (_resetAlarm?.isActive ?? false) || (_retryAlarm?.isActive ?? false);

  bool get canDraw => bridge.supports(DailySignBridge.drawMethod);
  bool get canReadOdds => bridge.supports(DailySignBridge.probabilitiesMethod);

  bool get visible => phase != DailySignPhase.hidden;
  bool get drawn => switch (phase) {
    DailySignPhase.shown ||
    DailySignPhase.failed ||
    DailySignPhase.unavailable => true,
    DailySignPhase.loading => _compactLoading,
    _ => false,
  };

  DailySignPresentation? presentation(int language) {
    final current = sign;
    return current == null
        ? null
        : DailySignPresentation(
            current,
            _words,
            baseWords,
            language,
            ships: _ships,
          );
  }

  void setLanguage(int language) {
    if (_stopped || _language == language) return;
    _language = language;
    _publishNickname();
  }

  void _publishNickname() {
    _nickname.value = phase == DailySignPhase.shown
        ? presentation(_language)?.nickname
        : null;
  }

  Object? _currentScope() {
    final owner = accountScope();
    if (owner == null ||
        !bridge.supports(DailySignBridge.readMethod) ||
        bridge.session.connectionModeChanging) {
      return null;
    }
    return (
      owner,
      bridge.session.activeGeneration,
      bridge.session.connectionModeRevision,
    );
  }

  void _capabilitiesChanged() {
    final epoch = _epoch;
    sync();
    if (!_stopped && visible && epoch == _epoch) notifyListeners();
  }

  void sync() {
    if (_stopped) return;
    final next = _currentScope();
    if (next == _scope) return;
    _scope = next;
    _epoch++;
    bridge.retire();
    _clearTime();
    _retryAlarm?.cancel();
    _reading = false;
    sign = null;
    motion = null;
    drawError = null;
    _compactLoading = false;
    _set(next == null ? DailySignPhase.hidden : DailySignPhase.loading);
    if (next != null) unawaited(refresh());
  }

  bool _current(int epoch) =>
      !_stopped &&
      epoch == _epoch &&
      _scope != null &&
      _scope == _currentScope();

  void _set(DailySignPhase next) {
    phase = next;
    _publishNickname();
    notifyListeners();
  }

  Future<void> refresh({bool quiet = false}) async {
    final epoch = _epoch;
    if (!_current(epoch) ||
        _reading ||
        phase == DailySignPhase.drawing ||
        phase == DailySignPhase.revealing) {
      return;
    }
    _reading = true;
    _retryAlarm?.cancel();
    final previous = phase;
    if (!quiet) {
      _compactLoading = drawn;
      _set(DailySignPhase.loading);
    }
    try {
      var reply = await bridge.read();
      if (!_current(epoch)) return;
      if (reply.status == DailySignStatus.ok &&
          reply.sign != null &&
          reply.sign?.day != reply.time?.day) {
        reply = await bridge.read();
      }
      if (!_current(epoch)) return;
      if (reply.errorCode == 'dailySign.account_changed') {
        if (phase != previous) _set(previous);
        return;
      }
      _rememberTime(reply);
      final base = await words.load(DailySignWordbookStore.baseVersion);
      final localized = reply.sign == null
          ? base
          : await words.load(reply.sign!.wordbookVersion);
      final ships = await words.loadShips(reply.sign?.shipVersion);
      if (!_current(epoch)) return;
      _ships = ships;
      baseWords = base;
      _words = localized;
      _apply(reply);
    } finally {
      if (_current(epoch)) _reading = false;
    }
  }

  Future<void> draw(
    double force, {
    required bool still,
    bool Function()? canAnimate,
  }) async {
    final epoch = _epoch;
    final time = _time;
    final day = time?.day;
    if (!_current(epoch) ||
        phase != DailySignPhase.ready ||
        day == null ||
        !bridge.supports(DailySignBridge.drawMethod)) {
      return;
    }
    final clickedAt = time!.serverTime.add(_serverSampleAge.elapsed);
    drawError = null;
    drawCount++;
    _set(DailySignPhase.drawing);
    var reply = await bridge.draw(day);
    if (!_current(epoch)) return;
    // A dropped write response can already have committed. Reconcile by read.
    final reconcile =
        reply.errorCode == 'bridge.timeout' ||
        reply.errorCode == 'bridge.disconnected' ||
        reply.errorCode == 'ACTIVITY_WRITE_RESULT_UNKNOWN' ||
        (reply.status == DailySignStatus.ok &&
            (reply.sign == null || reply.sign?.day != reply.time?.day));
    if (reconcile && !reply.dayMismatch) {
      reply = await bridge.read();
      if (!_current(epoch)) return;
    }
    if (reply.errorCode == 'dailySign.account_changed') {
      _set(DailySignPhase.ready);
      return;
    }
    // No sign came back (even after the read-back above): nothing was used
    // up. Stay drawable and say why, instead of replacing the strip with the
    // read-failure panel. A later tap draws again; a sign the host did keep
    // comes back on that tap.
    if (reply.sign == null &&
        (reply.status == DailySignStatus.failed ||
            reply.status == DailySignStatus.unavailable)) {
      drawError = reply.status == DailySignStatus.unavailable
          ? DailySignDrawError.network
          : DailySignDrawError.failed;
      _set(DailySignPhase.ready);
      return;
    }
    _rememberTime(reply);
    // The reply was lost and the read-back says there is no sign today: the
    // draw did not go through either. Same note and retry as a failed draw;
    // _apply still handles the host's time and a day that has rolled over.
    if (reconcile && reply.status == DailySignStatus.ok && reply.sign == null) {
      drawError = DailySignDrawError.network;
      _apply(reply);
      return;
    }
    final committed = reply.sign;
    if (committed != null) {
      final book = await words.load(committed.wordbookVersion);
      final ships = await words.loadShips(committed.shipVersion);
      if (!_current(epoch)) return;
      _words = book;
      _ships = ships;
    }
    // A same-day readback can have the same shape as a draw reply. Allow
    // three seconds for clock and transport skew around the last time sample.
    // The creation time, not the transport, decides: a slow draw whose reply
    // was lost and then read back was still made by this tap, and the strip
    // has been rolling for it, so it reveals.
    final createdAt = committed?.createdAt;
    final animate =
        !still &&
        (canAnimate?.call() ?? true) &&
        !reply.dayMismatch &&
        reply.status == DailySignStatus.ok &&
        createdAt != null &&
        !createdAt.isBefore(clickedAt.subtract(const Duration(seconds: 3))) &&
        committed?.day == day &&
        reply.time?.day == day;
    if (!reconcile &&
        reply.status == DailySignStatus.ok &&
        committed?.day == day &&
        reply.time?.day == day &&
        !reply.dayMismatch) {
      onDrawCommitted?.call(reply);
    }
    _apply(reply, force: animate ? force : null);
  }

  void _apply(DailySignReply reply, {double? force}) {
    _retryAlarm?.cancel();
    sign = null;
    motion = null;
    switch (reply.status) {
      // Register retry timers before publishing: a listener may stop this
      // controller synchronously inside _set, and _stop must see the timer.
      case DailySignStatus.unsupported:
        _clearTime();
        _retryAlarm = Timer(const Duration(minutes: 1), () {
          if (_current(_epoch) && phase == DailySignPhase.hidden) {
            unawaited(refresh(quiet: true));
          }
        });
        _set(DailySignPhase.hidden);
      case DailySignStatus.signedOut:
        _clearTime();
        _set(DailySignPhase.hidden);
      case DailySignStatus.unavailable:
        _retryAlarm = Timer(retryDelay, () => unawaited(refresh(quiet: true)));
        _set(DailySignPhase.unavailable);
      case DailySignStatus.failed:
        _set(DailySignPhase.failed);
      case DailySignStatus.ok:
        final time = reply.time!;
        if (reply.sign != null && reply.sign?.day != time.day) {
          _retryAlarm = Timer(
            retryDelay,
            () => unawaited(refresh(quiet: true)),
          );
          _set(DailySignPhase.unavailable);
          return;
        }
        sign = reply.sign;
        if (sign case final result?) {
          motion = force == null ? null : DailySignMotion(result, force);
          _set(
            motion == null ? DailySignPhase.shown : DailySignPhase.revealing,
          );
        } else {
          _set(DailySignPhase.ready);
        }
    }
  }

  void _rememberTime(DailySignReply reply) {
    final time = reply.time;
    if (reply.status != DailySignStatus.ok || time == null) return;
    _time = time;
    _serverSampleAge
      ..reset()
      ..start();
    final remaining = time.nextResetAt.difference(time.serverTime);
    _resetAlarm?.cancel();
    _resetAlarm = Timer(
      remaining <= Duration.zero ? const Duration(seconds: 1) : remaining,
      _reset,
    );
  }

  void _clearTime() {
    _resetAlarm?.cancel();
    _serverSampleAge.stop();
    _time = null;
  }

  void _reset() {
    final epoch = ++_epoch;
    bridge.retire();
    _reading = false;
    sign = null;
    motion = null;
    drawError = null;
    _clearTime();
    if (_current(epoch)) {
      _compactLoading = drawn;
      _set(DailySignPhase.loading);
      unawaited(refresh());
    }
  }

  void finishReveal(DailySignMotion ticket) {
    if (_stopped || !identical(motion, ticket)) return;
    motion = null;
    _set(DailySignPhase.shown);
  }

  Future<DailySignPresentation?> detail(DailySign initial, int language) async {
    final epoch = _epoch;
    if (!_current(epoch)) return null;
    final reply = await bridge.detail(initial.id);
    final result = reply.sign;
    if (!_current(epoch) ||
        result?.id != initial.id ||
        result?.day != reply.time?.day ||
        result?.id != sign?.id) {
      return null;
    }
    final dictionary = await words.load(result!.wordbookVersion);
    final ships = await words.loadShips(result.shipVersion);
    if (!_current(epoch) || result.id != sign?.id) return null;
    sign = result;
    _words = dictionary;
    _ships = ships;
    _set(DailySignPhase.shown);
    return presentation(language);
  }

  Future<DailySignProbabilities?> probabilities() async {
    final epoch = _epoch;
    if (!_current(epoch)) return null;
    final reply = await bridge.probabilities();
    return _current(epoch) ? reply.probabilities : null;
  }

  // A borrowed session can close while the home registration that listens to
  // this controller is still alive: hide and stop all I/O here, and leave the
  // listenables to the registration's own dispose.
  void _closed() {
    sign = null;
    motion = null;
    _set(DailySignPhase.hidden);
    _stop();
  }

  void _stop() {
    if (_stopped) return;
    _stopped = true;
    _epoch++;
    _clearTime();
    _retryAlarm?.cancel();
    bridge.retire();
    accountChanges.removeListener(sync);
    bridge.session.hostCapabilityChanges.removeListener(_capabilitiesChanged);
    bridge.session.closedChanged.removeListener(_closed);
    _removeGeneration();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stop();
    _nickname.dispose();
    super.dispose();
  }
}
