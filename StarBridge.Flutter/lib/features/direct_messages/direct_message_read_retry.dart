import 'dart:async';

import 'package:flutter/widgets.dart';

/// An interrupted read gets one immediate retry while one of its original
/// viewports is still visible. Later polls and activity start their own rounds.
final class DirectMessageReadRetry {
  final _views = <DirectMessageReadRetryView>{};
  ({bool Function() isCurrent, bool directoryOnly})? _pending;
  bool _retrying = false;

  DirectMessageReadRetryView attach() {
    final view = DirectMessageReadRetryView._(this);
    _views.add(view);
    return view;
  }

  bool Function()? capture() {
    if (_retrying) return null;
    final visits = {for (final view in _views) view: ?view._visit};
    return visits.isEmpty
        ? null
        : () => visits.entries.any(
            (entry) => identical(entry.key._visit, entry.value),
          );
  }

  void schedule(bool Function()? isCurrent, {required bool directoryOnly}) {
    if (isCurrent != null && isCurrent()) {
      _pending ??= (isCurrent: isCurrent, directoryOnly: directoryOnly);
    }
  }

  void drain({
    required bool markingRead,
    required Future<void> Function(bool directoryOnly) read,
  }) {
    final pending = _pending;
    if (pending == null || _retrying) return;
    if (!pending.isCurrent()) {
      clear();
      return;
    }
    if (markingRead && !pending.directoryOnly) return;
    clear();
    _retrying = true;
    unawaited(() async {
      try {
        await read(pending.directoryOnly);
      } finally {
        _retrying = false;
      }
    }());
  }

  void _visibilityChanged() {
    if (_pending?.isCurrent() == false) clear();
  }

  void clear() => _pending = null;

  void dispose() {
    clear();
    for (final view in _views) {
      view._visit = null;
    }
    _views.clear();
  }
}

/// Reading happens only while the app is in the foreground (or not yet known).
bool directMessageAppResumed() {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}

final class DirectMessageReadRetryView {
  DirectMessageReadRetryView._(this._owner);
  final DirectMessageReadRetry _owner;
  Object? _visit;

  void setVisible(bool visible) {
    if (visible) {
      _visit ??= Object();
    } else {
      _visit = null;
      _owner._visibilityChanged();
    }
  }

  void dispose() {
    setVisible(false);
    _owner._views.remove(this);
  }
}
