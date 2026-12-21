import 'dart:async';

import 'package:flutter/services.dart';

import '../../shared/diagnostics/loading_metrics.dart';
import 'application_lifecycle_port.dart';
import 'startup_native_window_port.dart';
import '../../shared/draft_flush.dart';
import '../../app/runtime/automatic_update_guard.dart';

final class MethodChannelApplicationLifecycle
    implements ApplicationLifecyclePort, StartupNativeWindowPort {
  MethodChannelApplicationLifecycle() {
    _channel.setMethodCallHandler(_handleNativeMethod);
    DraftFlushRegistry.edits.addListener(_draftEdited);
  }

  static const MethodChannel _channel = MethodChannel(
    'starbridge/application-lifecycle',
  );
  final StreamController<void> _closeRequests =
      StreamController<void>.broadcast(sync: true);
  final _startupRetry = StreamController<void>.broadcast(sync: true);
  final _startupUnavailable = StreamController<void>.broadcast(sync: true);
  bool _disposed = false;
  bool exitCommitted = false;
  int _voidedThrough = -2;
  final _draftExitWaits = <int, Completer<bool>>{};
  bool isDraftExitCurrent(int epoch) => !_disposed && epoch > _voidedThrough;

  Future<bool> waitForDraftExit(int epoch, Future<bool> saving) async {
    if (!isDraftExitCurrent(epoch)) return false;
    final cancelled = _draftExitWaits.putIfAbsent(epoch, Completer<bool>.new);
    try {
      return await Future.any([saving, cancelled.future]);
    } finally {
      if (identical(_draftExitWaits[epoch], cancelled)) {
        _draftExitWaits.remove(epoch);
      }
    }
  }

  void _voidDraftExit(int epoch) {
    if (epoch > _voidedThrough) _voidedThrough = epoch;
    for (final entry in _draftExitWaits.entries.toList()) {
      if (entry.key <= epoch && !entry.value.isCompleted) {
        entry.value.complete(false);
      }
    }
  }

  Future<bool> Function()? confirmFullExit;
  Future<void> Function()? silentUpdate;
  Future<bool> allowsSilentUpdate() async {
    try {
      return await _channel
              .invokeMethod<bool>('allowsSilentUpdate')
              .timeout(
                const Duration(milliseconds: 500),
                onTimeout: () => false,
              ) ==
          true;
    } on Object {
      return false;
    }
  }

  Future<bool> beginSilentUpdate() async {
    try {
      return await _channel.invokeMethod<bool>('beginSilentUpdate') == true;
    } on Object {
      return false;
    }
  }

  void _draftEdited() => unawaited(_invoke('draftEdited'));
  Future<int> beginDraftExit() async {
    try {
      return await _channel.invokeMethod<int>('beginDraftExit') ?? -1;
    } on MissingPluginException {
      return -1;
    }
  }

  Future<void> showAfterDraftFailure(int epoch) =>
      _invoke('showAfterDraftFailure', {'epoch': epoch});
  Future<bool> completeDraftExit(int epoch) async {
    try {
      return await _channel.invokeMethod<bool>('completeDraftExit', {
            'epoch': epoch,
          }) ==
          true;
    } on MissingPluginException {
      return true;
    }
  }

  @override
  Stream<void> get closeRequests => _closeRequests.stream;

  @override
  Stream<void> get startupRetryRequests => _startupRetry.stream;

  @override
  Stream<void> get startupWindowUnavailable => _startupUnavailable.stream;

  @override
  Future<StartupNativeWindowState> startupWindowState() async {
    try {
      final data = await _channel.invokeMapMethod<String, Object?>(
        'startupWindowState',
      );
      return StartupNativeWindowState(
        active: data?['active'] == true,
        language: data?['language'] as String?,
        firstPaintMs: data?['firstPaintMs'] as int?,
        elapsedMs: data?['elapsedMs'] as int?,
        logFolder: data?['logFolder'] as String?,
        clientVersion: data?['clientVersion'] as String?,
      );
    } on MissingPluginException {
      return const StartupNativeWindowState();
    }
  }

  @override
  Future<void> startupProgress(Map<String, Object?> progress) =>
      _invoke('startupProgress', progress);

  @override
  Future<bool> saveStartupWindowRecord(
    String language,
    bool startMinimized,
  ) async {
    try {
      return await _channel.invokeMethod<bool>('saveStartupWindowRecord', {
            'language': language,
            'startMinimized': startMinimized,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> configure(ApplicationWindowBehavior behavior) =>
      _invoke('configure', {
        'keepRunningInBackground': behavior.keepRunningInBackground,
        'startMinimized': behavior.startMinimized,
      });

  @override
  Future<void> hideToTray({required bool showHint, bool quiet = false}) =>
      _invoke('hideToTray', {'showHint': showHint, 'quiet': quiet});

  @override
  Future<void> exitApplication() async {
    try {
      exitCommitted =
          await _channel.invokeMethod<bool>('exitApplication') == true;
    } on MissingPluginException {
      exitCommitted = false;
    }
    if (!exitCommitted) AutomaticUpdateGuard.instance.finishExit();
  }

  @override
  Future<void> cancelCloseRequest() => _invoke('cancelCloseRequest');

  Future<Object?> _handleNativeMethod(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'draftExitVoided':
        exitCommitted = false;
        AutomaticUpdateGuard.instance.finishExit();
        AutomaticUpdateGuard.instance.invalidate();
        final args = call.arguments;
        final epoch = args is Map ? args['epoch'] : null;
        if (epoch is int) _voidDraftExit(epoch);
      case 'fullExitRequested':
        if (confirmFullExit != null) return confirmFullExit!();
        // The runner owns the failure notice when no runtime is attached.
        return DraftExitConfirmation().confirm(onFailure: () async {});
      case 'silentUpdateRequested':
        if (await beginSilentUpdate()) await silentUpdate?.call();
        // Native checks the same saved epoch before committing. Keep writes
        // frozen until process exit; draftExitVoided releases a cancelled round.
        exitCommitted = true;
        return true;
      case 'closeRequested':
        _closeRequests.add(null);
      case 'startupRetryRequested':
        _startupRetry.add(null);
      case 'startupHandoffTimeout':
        LoadingMetrics.current?.nativeLoadingHandoffTimeout();
      case 'startupNativeWindowUnavailable':
        _startupUnavailable.add(null);
    }
    return null;
  }

  static Future<void> _invoke(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Widget tests intentionally run without the Win32 runner.
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final wait in _draftExitWaits.values) {
      if (!wait.isCompleted) wait.complete(false);
    }
    _draftExitWaits.clear();
    DraftFlushRegistry.edits.removeListener(_draftEdited);
    _channel.setMethodCallHandler(null);
    unawaited(_closeRequests.close());
    unawaited(_startupRetry.close());
    unawaited(_startupUnavailable.close());
  }
}
