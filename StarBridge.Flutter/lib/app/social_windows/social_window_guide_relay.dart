import 'dart:async';

import 'window_generation.dart';

import 'package:flutter/foundation.dart';

import '../../shared/guide/guide_scope.dart';
import '../../shared/guide/guide_windows_notice.dart';

/// Primary-engine guide state and bounded actions for one notification window.
final class SocialWindowGuideRelay {
  SocialWindowGuideRelay({
    required this.enabled,
    required this.pulse,
    WindowGeneration? generation,
  }) : generation = generation ?? WindowGeneration();

  final WindowGeneration generation;

  final bool enabled;
  final VoidCallback pulse;
  GuideHub? _guide;
  Listenable? _changes;
  bool _failed = false, _disposed = false;
  Future<bool>? _enabling;
  int? _guideEpoch;

  set guide(GuideHub? hub) {
    if (_disposed || identical(hub, _guide)) return;
    _changes?.removeListener(pulse);
    _guide = hub;
    generation.update(opening: hub?.controller.epoch ?? 0, scope: hub);
    _guideEpoch = hub?.controller.epoch;
    _enabling = null;
    _failed = false;
    _changes = hub == null || !enabled
        ? null
        : Listenable.merge([
            hub.controller,
            hub.windowsNoticeRequested,
            hub.windowsNoticeEnabledHere,
            ?hub.windowsNotice?.state,
          ]);
    _changes?.addListener(pulse);
    pulse();
  }

  Map<String, Object?>? get snapshot {
    final hub = _guide, port = _guide?.windowsNotice;
    if (hub == null || port == null) return null;
    if (_guideEpoch != hub.controller.epoch) {
      _guideEpoch = hub.controller.epoch;
      generation.update(opening: hub.controller.epoch, scope: hub);
      _enabling = null;
      _failed = false;
    }
    final state = port.state.value;
    final requested =
        hub.windowsNoticeRequested.value &&
        (state == GuideWindowsNoticeState.off ||
            state == GuideWindowsNoticeState.on);
    return _enabling != null || guideWindowsNoticeCardVisible(hub) || requested
        ? {
            'on': state == GuideWindowsNoticeState.on,
            'busy': _enabling != null,
            'failed': _failed,
          }
        : null;
  }

  Future<bool> act(Object? args) async {
    final hub = _guide, port = _guide?.windowsNotice;
    if (_disposed ||
        !enabled ||
        hub == null ||
        port == null ||
        args is! Map ||
        snapshot == null) {
      return false;
    }
    final pending = _enabling;
    if (pending != null) {
      if (args['op'] != 'enable') return false;
      return pending;
    }
    switch (args['op']) {
      case 'later':
        hub.windowsNoticeRequested.value = false;
        hub.controller.markDone(guideWindowsNoticeId);
        return true;
      case 'close':
        hub.windowsNoticeEnabledHere.value = false;
        hub.windowsNoticeRequested.value = false;
        return true;
      case 'enable':
        final completion = Completer<bool>();
        _enabling = completion.future;
        _failed = false;
        pulse();
        unawaited(_enable(hub, port, completion));
        return completion.future;
      default:
        return false;
    }
  }

  Future<void> _enable(
    GuideHub hub,
    GuideWindowsNoticePort port,
    Completer<bool> completion,
  ) async {
    final epoch = hub.controller.epoch;
    bool current() =>
        !_disposed &&
        identical(hub, _guide) &&
        epoch == hub.controller.epoch &&
        identical(_enabling, completion.future);
    var ok = false;
    try {
      ok = await generation.guarded(() => port.enable());
    } on Object {
      // Keep the card available for an explicit retry, including port errors.
    }
    if (!current()) {
      completion.complete(false);
      return;
    }
    _enabling = null;
    _failed = !ok;
    if (ok) {
      hub.windowsNoticeEnabledHere.value = true;
      hub.controller.markDone(guideWindowsNoticeId);
    }
    pulse();
    completion.complete(ok);
  }

  /// An account scope retired while the device operation was still pending.
  void invalidate() {
    generation.update(opening: generation.instance + 1);
    _enabling = null;
    _failed = false;
  }

  void dispose() {
    generation.close();
    _disposed = true;
    _changes?.removeListener(pulse);
    _changes = null;
    _guide = null;
  }
}
