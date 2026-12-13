import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' show Locale;

import '../../platform/lifecycle/startup_native_window_port.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../diagnostics/loading_diagnostics.dart';
import 'startup_failure_details.dart';
import 'startup_session.dart';

String startupLanguage(Locale locale) {
  if (locale.languageCode != 'zh') return 'en';
  return locale.scriptCode == 'Hant' ||
          const {'TW', 'HK', 'MO'}.contains(locale.countryCode)
      ? 'zh-Hant'
      : 'zh-Hans';
}

final class StartupNativeWindowBinding {
  StartupNativeWindowBinding({
    required this.session,
    required this.port,
    required this.onRetry,
    required this.onWindowChanged,
    required this.retryDelay,
    Duration Function()? elapsed,
    this.afterFrame = _afterFrame,
  }) : _clock = elapsed ?? (Stopwatch()..start()).elapsedNow {
    session.addListener(_phaseChanged);
    _retry = port.startupRetryRequests.listen((_) => unawaited(onRetry()));
    _unavailable = port.startupWindowUnavailable.listen(
      (_) => _setActive(false),
    );
  }

  final StartupSession session;
  final StartupNativeWindowPort port;
  final Future<void> Function() onRetry;
  final void Function() onWindowChanged;
  final Duration retryDelay;
  final Duration Function() _clock;
  Duration? _launchOffset;
  Duration _elapsed() => _clock() + (_launchOffset ?? Duration.zero);
  final void Function(VoidCallback) afterFrame;
  late final StreamSubscription<void> _retry, _unavailable;
  String _language = 'en';
  String? _logFolder;
  String? _clientVersion;
  StartupFailure? _hostError, _settingsError;
  Duration? _firstFailure, _hostFailure, _retryDue;
  Timer? _updates;
  bool _completeScheduled = false;
  int _manual = 0, _automatic = 0;
  bool _disposed = false, _reportedPaint = false;
  (String, bool)? _lastRecord;
  Future<void> _recordWrite = Future.value();

  static void _afterFrame(VoidCallback callback) {
    SchedulerBinding.instance.addPostFrameCallback((_) => callback());
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  Future<void> refreshWindow({String? confirmedLanguage}) async {
    StartupNativeWindowState native;
    try {
      native = await port.startupWindowState();
    } on Exception {
      native = const StartupNativeWindowState();
    }
    if (_disposed) return;
    _language = confirmedLanguage ?? native.language ?? _language;
    _logFolder = native.logFolder;
    _clientVersion = native.clientVersion;
    final elapsedMs = native.elapsedMs;
    if (elapsedMs != null) {
      final offset = Duration(milliseconds: elapsedMs) - _clock();
      _launchOffset ??= offset.isNegative ? Duration.zero : offset;
    }
    final paint = native.firstPaintMs;
    if (!_reportedPaint && paint != null) {
      LoadingMetrics.current?.nativeLoadingFirstPaint(paint);
      _reportedPaint = true;
    }
    _setActive(native.active);
    if (native.active) _phaseChanged();
  }

  void _setActive(bool active) {
    if (_disposed || session.nativeWindowActive == active) return;
    session.nativeWindowActive = active;
    if (!active) {
      _updates?.cancel();
      _updates = null;
      _completeScheduled = false;
    }
    onWindowChanged();
  }

  void hostFailure(StartupFailure failure) {
    _hostError = failure;
    _hostFailure ??= _elapsed();
    _firstFailure ??= _hostFailure;
    _retryDue = _elapsed() + retryDelay;
  }

  void settingsFailure(StartupFailure failure) {
    _settingsError = failure;
    _firstFailure ??= _elapsed();
  }

  void retryAttempt({required bool automatic}) {
    if (session.complete) return;
    if (automatic) {
      _automatic++;
      _retryDue = null;
    } else {
      _manual++;
    }
    // The existing reconnect timer owns the attempt. The display ticker
    // publishes the updated counts while the surface remains in failure.
  }

  void preferencesConfirmed(String language, bool startMinimized) {
    final changed = _language != language;
    _language = language;
    if (changed && !session.complete) _phaseChanged();
    final record = (language, startMinimized);
    if (_lastRecord == record) return;
    _lastRecord = record;
    _recordWrite = _recordWrite.then((_) async {
      try {
        if (await port.saveStartupWindowRecord(language, startMinimized)) {
          return;
        }
      } on Exception {
        // The startup flow does not depend on the device hint.
      }
      if (_lastRecord == record) _lastRecord = null;
      LoadingDiagnostics.stage('nativeLoadingRecordWriteFailed');
      debugPrint('Unable to save the startup window preference record.');
    });
  }

  Map<String, Object?> snapshot(
    StartupPhase phase, {
    bool shellFrameRequested = false,
  }) {
    final elapsed = _elapsed();
    final host = phase == StartupPhase.hostUnavailable;
    final failed = host || phase == StartupPhase.preferencesUnavailable;
    final due = _retryDue;
    final available =
        failed &&
        (!host ||
            (_hostFailure != null &&
                elapsed - _hostFailure! >= const Duration(seconds: 30)));
    final failure = host ? _hostError : _settingsError;
    final detail = available
        ? StartupFailureDetails(
            language: _language,
            host: host,
            failure: failure,
            totalSeconds: elapsed.inSeconds,
            failureSeconds: (elapsed - (_firstFailure ?? elapsed)).inSeconds,
            automaticRetries: _automatic,
            manualRetries: _manual,
            clientVersion: _clientVersion,
          )
        : null;
    return {
      'phase': phase == StartupPhase.accountUnavailable
          ? 'complete'
          : phase.name,
      'language': _language,
      'shellFrameRequested': shellFrameRequested,
      'retryInSeconds': host && due != null
          ? max(0, ((due - elapsed).inMilliseconds / 1000).ceil())
          : null,
      'detailsAvailable': available,
      'detailsText': detail?.body,
      'diagnosticsText': detail?.diagnostics,
      'logFolder': available ? _logFolder : null,
    };
  }

  void _phaseChanged() {
    if (_disposed || !session.nativeWindowActive) return;
    final phase = session.value;
    _updates?.cancel();
    _updates = null;
    if (phase == StartupPhase.complete) {
      if (_completeScheduled) return;
      _completeScheduled = true;
      // Start the native watchdog now. Only request the verifying raster
      // after Flutter has built the shell.
      unawaited(_publish(phase));
      afterFrame(() {
        if (!_disposed && session.nativeWindowActive) {
          unawaited(_publish(phase, shellFrameRequested: true));
        }
      });
      return;
    }
    unawaited(_publish(phase));
    if (phase == StartupPhase.hostUnavailable ||
        phase == StartupPhase.preferencesUnavailable) {
      _updates = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_disposed && session.nativeWindowActive) {
          unawaited(_publish(phase));
        }
      });
    }
  }

  Future<void> _publish(
    StartupPhase phase, {
    bool shellFrameRequested = false,
  }) async {
    try {
      await port.startupProgress(
        snapshot(phase, shellFrameRequested: shellFrameRequested),
      );
    } on Exception {
      LoadingDiagnostics.stage('nativeLoadingProgressFailed');
    }
  }

  void dispose() {
    _disposed = true;
    session.removeListener(_phaseChanged);
    _updates?.cancel();
    unawaited(_retry.cancel());
    unawaited(_unavailable.cancel());
  }
}

extension on Stopwatch {
  Duration elapsedNow() => elapsed;
}
