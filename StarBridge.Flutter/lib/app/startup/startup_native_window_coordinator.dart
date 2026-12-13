import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/lifecycle/application_lifecycle_port.dart';
import '../../platform/lifecycle/startup_native_window_port.dart';
import 'startup_failure_details.dart';
import 'startup_native_window_binding.dart';
import 'startup_session.dart';

/// The runtime host's side of the native loading window: whether to bind at
/// all, the configure hand-off, retry bookkeeping and failure forwarding.
final class StartupNativeWindowCoordinator {
  StartupNativeWindowCoordinator._(this._binding, this._session);

  /// Binds only when the runner has a native side to answer the channel
  /// (tests and older runners have none, and would never answer); otherwise
  /// returns null and [connect] runs straight away.
  static StartupNativeWindowCoordinator? start({
    required ApplicationLifecyclePort lifecycle,
    required bool available,
    required StartupSession session,
    required Future<void> Function() onRetry,
    required VoidCallback onWindowChanged,
    required Duration retryDelay,
    required VoidCallback connect,
  }) {
    if (!available || lifecycle is! StartupNativeWindowPort) {
      connect();
      return null;
    }
    final binding = StartupNativeWindowBinding(
      session: session,
      port: lifecycle as StartupNativeWindowPort,
      onRetry: onRetry,
      onWindowChanged: onWindowChanged,
      retryDelay: retryDelay,
    );
    unawaited(binding.refreshWindow().whenComplete(connect));
    return StartupNativeWindowCoordinator._(binding, session);
  }

  final StartupNativeWindowBinding _binding;
  final StartupSession _session;
  Future<void>? _configuration;
  bool _retrying = false;

  /// Completes once the runner applied the confirmed window behavior and the
  /// window state was read again (or at once if nothing is pending).
  Future<void> get configured => _configuration ?? Future<void>.value();

  void preferencesConfirmed(
    Future<void> configure,
    String language, {
    required bool startMinimized,
  }) {
    _binding.preferencesConfirmed(language, startMinimized);
    if (_session.complete) {
      unawaited(configure);
      return;
    }
    _configuration = configure.then(
      (_) => _binding.refreshWindow(confirmedLanguage: language),
    );
  }

  /// One manual retry at a time, counted for the diagnostics.
  Future<void> manualRetry(Future<void> Function() prepare) async {
    if (_retrying) return;
    _retrying = true;
    _binding.retryAttempt(automatic: false);
    try {
      await prepare();
    } finally {
      _retrying = false;
    }
  }

  void automaticRetry() => _binding.retryAttempt(automatic: true);

  void settingsFailure(Object? error, String fallback) =>
      _binding.settingsFailure(StartupFailure.fromError(error, fallback));

  void hostFailure(Object? error) => _binding.hostFailure(
    StartupFailure.fromError(error, 'host.start_failed'),
  );

  void hostTerminated(String code, int? exitCode) =>
      _binding.hostFailure(StartupFailure(code, exitCode));

  void dispose() => _binding.dispose();
}
