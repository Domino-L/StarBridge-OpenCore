import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/runtime/game_recognition_notice.dart';
import '../gameplay_time/gameplay_time_controller.dart';
import 'game_log_controller.dart';

export '../../app/runtime/game_recognition_notice.dart';

/// Projects header attention into a delayed signed-in or immediate local notice.
final class GameRecognitionNoticeMonitor extends ChangeNotifier
    implements ValueListenable<GameRecognitionNotice?> {
  GameRecognitionNoticeMonitor({
    required this._gameLog,
    required this._signedIn,
    required this._gameplayTime,
    this._pauseDelay = const Duration(minutes: 1),
  }) {
    _gameLog.addListener(_update);
    _signedIn.addListener(_update);
    _gameplayTime?.addListener(_update);
    _update();
  }

  final ValueListenable<GameLogView> _gameLog;
  final ValueListenable<bool> _signedIn;
  final ValueListenable<GameplayTimeView>? _gameplayTime;
  final Duration _pauseDelay;
  Timer? _pauseTimer;
  bool _pauseReady = false;
  GameRecognitionNotice? _value;

  @override
  GameRecognitionNotice? get value => _value;

  void _update() {
    final log = _gameLog.value;
    final signedIn = _signedIn.value;
    final time = _gameplayTime?.value;
    final resolvingOwner =
        log.error == 'ownerPending' || log.error == 'accountChanged';
    final logPaused =
        log.visible && (log.error != null || log.match == 'mismatch');
    final identityRefused =
        time != null &&
        time.visible &&
        !time.connectionUnavailable &&
        time.error == 'identityUnconfirmed';
    if (signedIn && !resolvingOwner && (logPaused || identityRefused)) {
      if (_pauseReady) {
        _publish(
          logPaused
              ? GameRecognitionNotice(
                  kind: GameRecognitionNoticeKind.paused,
                  reason: log.error != null
                      ? GameRecognitionNoticeReason.readError
                      : GameRecognitionNoticeReason.handleMismatch,
                )
              : const GameRecognitionNotice(
                  kind: GameRecognitionNoticeKind.playtimePaused,
                  reason: GameRecognitionNoticeReason.playtimeIdentity,
                ),
        );
      } else {
        _pauseTimer ??= Timer(_pauseDelay, () {
          _pauseTimer = null;
          _pauseReady = true;
          _update();
        });
        _publish(null);
      }
      return;
    }

    _pauseTimer?.cancel();
    _pauseTimer = null;
    _pauseReady = false;

    // Keep this predicate aligned with GameLogHeaderCell.log.
    final pendingIdentity =
        log.visible &&
        log.error == null &&
        log.match != 'mismatch' &&
        log.enabled &&
        log.path == null &&
        log.localIdentityConfirmed == false;
    final reason = !signedIn && pendingIdentity
        ? switch (log.localIdentityBlocked) {
            'handleChanged' => GameRecognitionNoticeReason.handleChanged,
            'confirmRequired' => GameRecognitionNoticeReason.confirmRequired,
            _ => null,
          }
        : null;
    _publish(
      reason == null
          ? null
          : GameRecognitionNotice(
              kind: GameRecognitionNoticeKind.confirmHandle,
              reason: reason,
            ),
    );
  }

  void _publish(GameRecognitionNotice? next) {
    if (_value == next) return;
    _value = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _pauseTimer?.cancel();
    _gameLog.removeListener(_update);
    _signedIn.removeListener(_update);
    _gameplayTime?.removeListener(_update);
    super.dispose();
  }
}
