import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../social_windows/window_opening_source.dart';
import '../../platform/storage/starbridge_data_root.dart';

import 'frame_pace_log.dart';

/// Event-only, local diagnostics. Never accepts a snapshot or account data.
abstract final class SocialWindowOpenDiagnostics {
  static FramePaceLog? _defaultLog() {
    if (!Platform.isWindows ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    final local = StarBridgeDataRoot.device.bootstrap;
    if (local == null || local.isEmpty) return null;
    final sep = Platform.pathSeparator;
    return FramePaceLog(
      Directory('$local${sep}Diagnostics'),
      name: 'social-window-open.jsonl',
      olderName: 'social-window-open.1.jsonl',
    );
  }

  static final FramePaceLog? _log = _defaultLog();

  /// Test-only redirect; production always uses the bounded local file.
  @visibleForTesting
  static final testLog = ValueNotifier<FramePaceLog?>(null);
  static FramePaceLog? get _writer => testLog.value ?? _log;

  static SocialWindowOpenAttempt begin(String kind) =>
      SocialWindowOpenAttempt._(
        kind,
        captureWindowOpeningSource().name,
        DateTime.now().toUtc().toIso8601String(),
        _writer,
      );

  static Future<void> mainActivation(Object? value) async {
    final writer = _writer;
    if (writer == null || value is! Map) return;
    // Whitelist and type-check every field, including native messages.
    await writer.append([
      {
        'at': DateTime.now().toUtc().toIso8601String(),
        'kind': 'main-window-activation',
        for (final key in ['firstActivateMs', 'firstMouseDownMs'])
          key: value[key] is int ? value[key] : null,
        'firstMouseDownActive': value['firstMouseDownActive'] is bool
            ? value['firstMouseDownActive']
            : null,
      },
    ]);
  }
}

final class SocialWindowOpenAttempt {
  SocialWindowOpenAttempt._(this.kind, this.source, this.at, this._writer);
  final String kind, source, at;
  final FramePaceLog? _writer;
  String result = 'failed';
  bool _finished = false;

  /// Called exactly once by the shell, after the bool show reply. No timers,
  /// visibility listeners, hidden-window writes, or work during idle warm-up.
  Future<void> finish() async {
    if (_finished) return;
    _finished = true;
    final writer = _writer;
    if (writer == null) return;
    Map<Object?, Object?> state = const {};
    try {
      state =
          await MethodChannel('starbridge/$kind-primary')
              .invokeMapMethod<Object?, Object?>('diagnose') ??
          const {};
    } catch (_) {
      // Read-only diagnostics cannot change the opening result or its UI.
    }
    await writer.append([
      {
        'at': at,
        'kind': kind,
        'source': source,
        'result': result,
        'sinceStartMs': state['sinceStartMs'] is int
            ? state['sinceStartMs']
            : null,
        for (final key in [
          'mainActive',
          'nativeShown',
          'visible',
          'iconic',
          'foreground',
          'rectIntersectsMonitor',
          'ownerVisible',
          'ownerForeground',
        ])
          key: key == 'nativeShown' && result != 'opened' && result != 'failed'
              ? null
              : state[key] is bool
              ? state[key]
              : null,
      },
    ]);
  }
}
