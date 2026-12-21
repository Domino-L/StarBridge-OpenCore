import 'package:flutter/foundation.dart';

import '../../features/game_log/game_recognition_notice.dart';
import '../runtime/sharing_status_monitor.dart';
import '../shell/chrome/shell_chrome_projection.dart';
import 'app_composition.dart';

/// Top-bar indicator sources (sharing status, D715 recognition notice).
/// Each is created on first use and released before what it listens to.
final class ShellIndicatorSources {
  ShellIndicatorSources(this._app);

  final AppComposition _app;
  SharingStatusMonitor? _sharingStatus;
  GameRecognitionNoticeMonitor? _gameRecognition;

  SharingStatusMonitor? get sharingStatus => _app.localPrivacy == null
      ? null
      : _sharingStatus ??= SharingStatusMonitor(
          controller: _app.localPrivacy!,
          presence: _app.manualPresence?.source.controller,
        );

  /// Never created without a game log.
  GameRecognitionNoticeMonitor? get gameRecognition => _app.gameLog == null
      ? null
      : _gameRecognition ??= GameRecognitionNoticeMonitor(
          gameLog: _app.gameLog!,
          signedIn: _ShellSignedIn(_app.shellChrome.projection),
          gameplayTime: _app.gameplayTime,
        );

  void releaseSharingStatus() => _sharingStatus?.dispose();

  void releaseGameRecognition() => _gameRecognition?.dispose();
}

/// Borrows the shell projection's sign-in flag without another owner.
final class _ShellSignedIn implements ValueListenable<bool> {
  const _ShellSignedIn(this.source);
  final ValueListenable<ShellChromeProjection> source;

  @override
  bool get value => source.value.accountSignedIn;
  @override
  void addListener(VoidCallback listener) => source.addListener(listener);
  @override
  void removeListener(VoidCallback listener) => source.removeListener(listener);
}
