import 'window_generation.dart';

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';

/// D634: one dormant, one-shot timer. A refusal is retried only on next hide.
final class WindowIdleReclaim {
  WindowIdleReclaim(this.channel, {WindowGeneration? generation})
    : generation = generation ?? WindowGeneration();
  final WindowGeneration generation;
  // D725：与原生 kRetiredTimeoutMilliseconds 一致。
  static const hiddenLifetime = Duration(minutes: 1);
  final MethodChannel channel;
  Timer? _timer;
  DateTime? _hiddenSince;
  bool _attempted = false;
  bool _disposed = false;

  void cancel() {
    pause();
    _hiddenSince = null;
    _attempted = false;
  }

  /// Pause while native prepare invalidates any in-flight reclaim.
  void pause() {
    generation.update(opening: generation.instance + 1);
    _timer?.cancel();
    _timer = null;
  }

  void hidden() {
    cancel();
    _hiddenSince = clock.now();
    resume();
  }

  /// Reuse keeps the original hide instant; a cold prepare starts its own.
  void resume() {
    pause();
    if (_attempted) return;
    if (_disposed) return;
    _hiddenSince ??= clock.now();
    final remaining = hiddenLifetime - clock.now().difference(_hiddenSince!);
    _timer = Timer(remaining.isNegative ? Duration.zero : remaining, () {
      _timer = null;
      _attempted = true;
      unawaited(_reclaim());
    });
  }

  Future<void> _reclaim() async {
    try {
      if (await generation.guarded(
            () => channel.invokeMethod<bool>('reclaim'),
          ) ==
          true) {
        _hiddenSince = null;
        _attempted = false;
      }
    } on PlatformException {
      // Unknown draft/window state is a refusal, never a retry loop.
    } on MissingPluginException {
      // A missing native window needs no reclamation or page navigation.
    }
  }

  void dispose() {
    _disposed = true;
    cancel();
  }
}
