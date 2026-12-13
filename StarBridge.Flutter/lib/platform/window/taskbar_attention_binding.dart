import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Count-only, application-lifetime projection. Focus, popups and delivery
/// preferences are not read receipts. No new business polling lives here.
/// Share one scope across replacements within a single application lifetime.
/// Independent application lifetimes must not suppress each other's updates.
final class TaskbarAttentionScope {
  Object? _active;
}

/// How unread direct messages flash the taskbar (ChatFlash074, user 11-21).
/// With [chatFlash] the native side gets the badge and the main-window flash
/// separately, and a signal per newly arrived direct message; it decides
/// whether the separate chat window or the main window flashes.
final class TaskbarChatFlash {
  const TaskbarChatFlash({
    required this.flashPending,
    required this.messagesPending,
    required this.mode,
    required this.arrivals,
    this.quiet,
    this.postQuietBaselineActive,
    this.startupQuietPending,
    this.workCounts,
  });

  /// Work that flashes the main window, direct messages excluded.
  final bool Function() flashPending;

  /// Unread direct messages (they keep the badge either way).
  final bool Function() messagesPending;

  /// `always`, `minimized` or `never`.
  final String Function() mode;

  /// Increases once per newly arrived direct message batch.
  final ValueListenable<int> arrivals;

  final bool Function()? quiet;
  final bool Function()? postQuietBaselineActive;
  final bool Function()? startupQuietPending;

  /// Counts kept separately so new work can flash even with older unread work.
  final List<int> Function()? workCounts;
}

final class TaskbarAttentionBinding {
  TaskbarAttentionBinding({
    required this.scope,
    required List<Listenable> changes,
    required this.pending,
    required this.reduceMotion,
    this.publish,
    this.chatFlash,
    this.publishArrival,
  }) : _changes = Listenable.merge(changes) {
    scope._active = _owner;
    _changes.addListener(_changed);
    _arrivals = chatFlash?.arrivals.value ?? 0;
    chatFlash?.arrivals.addListener(_arrivalsChanged);
    _changed();
  }
  final TaskbarChatFlash? chatFlash;
  final Future<void> Function()? publishArrival;
  int _arrivals = 0;
  List<int>? _quietWork;
  bool _quietMessages = false;

  void _arrivalsChanged() {
    final flash = chatFlash!;
    final next = flash.arrivals.value;
    final arrived = next > _arrivals;
    _arrivals = next;
    if (arrived &&
        !_disposed &&
        identical(_owner, scope._active) &&
        !_onlyUpdateBaseline(flash.quiet?.call() ?? false) &&
        flash.startupQuietPending?.call() != true) {
      _quietMessages = false;
      _changed();
      _pendingArrivals++;
      unawaited(_flush());
    }
  }

  Future<void> _arrive() async {
    try {
      if (publishArrival != null) {
        await publishArrival!();
      } else {
        await _channel.invokeMethod<void>('directMessageArrived');
      }
    } on Object {
      // Older Runner versions have no chat-window flash.
    }
  }

  static const _channel = MethodChannel('starbridge/application-lifecycle');
  final TaskbarAttentionScope scope;
  final Object _owner = Object();
  final Listenable _changes;
  final bool Function() pending, reduceMotion;
  final Future<void> Function(Map<String, Object?>)? publish;
  Map<String, Object?>? _last;
  bool _disposed = false, _publishing = false, _dirty = false;
  int _pendingArrivals = 0;

  bool _onlyUpdateBaseline(bool quiet) =>
      quiet || chatFlash?.postQuietBaselineActive?.call() == true;

  bool _flashWork(TaskbarChatFlash flash, bool baselineOnly) {
    final counts = flash.workCounts?.call() ?? [flash.flashPending() ? 1 : 0];
    if (baselineOnly) {
      _quietWork = List<int>.of(counts);
      return false;
    }
    final quietWork = _quietWork;
    if (quietWork == null) return flash.flashPending();
    var hasNewWork = false;
    for (var i = 0; i < counts.length; i++) {
      if (counts[i] < quietWork[i]) quietWork[i] = counts[i];
      if (counts[i] > quietWork[i]) hasNewWork = true;
    }
    return hasNewWork;
  }

  void _changed() {
    final flash = chatFlash;
    final quiet = flash?.quiet?.call() ?? false;
    final baselineOnly = _onlyUpdateBaseline(quiet);
    final startupQuietPending = flash?.startupQuietPending?.call() ?? false;
    final messages = flash?.messagesPending() ?? false;
    if (baselineOnly || startupQuietPending) _pendingArrivals = 0;
    if (baselineOnly) {
      _quietMessages = messages;
    } else if (!messages) {
      _quietMessages = false;
    }
    final next = <String, Object?>{
      'pending': pending(),
      'reduceMotion': reduceMotion(),
      if (flash != null) ...{
        'flashPending': _flashWork(flash, baselineOnly) && !startupQuietPending,
        'messagesPending':
            messages && !baselineOnly && !startupQuietPending && !_quietMessages,
        'flashMode': flash.mode(),
        'quiet': quiet || startupQuietPending,
      },
    };
    if (mapEquals(next, _last)) return;
    _last = next;
    _dirty = true;
    unawaited(_flush());
  }

  Future<void> _flush() async {
    if (_publishing || _disposed) return;
    _publishing = true;
    try {
      while (!_disposed && (_dirty || _pendingArrivals > 0)) {
        if (_dirty) {
          _dirty = false;
          await _send(_last!);
        } else {
          _pendingArrivals--;
          if (identical(_owner, scope._active)) await _arrive();
        }
      }
    } on Object {
      // Older Runner versions may not provide this optional presentation seam.
      _last = null;
    } finally {
      _publishing = false;
      if (_disposed) {
        await _send(const {'pending': false, 'reduceMotion': true})
            .catchError((Object _) {});
      }
    }
  }

  Future<void> _send(Map<String, Object?> value) async {
    if (!identical(_owner, scope._active)) return;
    try {
      if (publish != null) {
        await publish!(value);
      } else {
        await _channel.invokeMethod<void>('setTaskbarAttention', value);
      }
    } on MissingPluginException {
      // Unsupported platforms have no taskbar.
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _changes.removeListener(_changed);
    chatFlash?.arrivals.removeListener(_arrivalsChanged);
    if (!_publishing) {
      unawaited(
        _send(const {'pending': false, 'reduceMotion': true})
            .catchError((Object _) {}),
      );
    }
  }
}
