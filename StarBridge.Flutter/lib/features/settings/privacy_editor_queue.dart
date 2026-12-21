import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';

/// Each accepted gesture owns a write. Pending patches are replayed over the
/// latest receipt, so a failed gesture cannot leak into a later field's save.
class PrivacyEditorQueue<T> extends ChangeNotifier {
  final _waiting = Queue<_EditorChange<T>>();
  Completer<void>? _idle;
  bool _running = false;
  bool _disposed = false;
  int _epoch = 0;
  String? _notice;
  final _failures = <Object, String>{};
  String? get errorKey => _notice ?? _failures.values.firstOrNull;

  bool get busy => _running || _waiting.isNotEmpty;
  Future<void> get settled => _idle?.future ?? Future<void>.value();
  T value(T confirmed) {
    for (final change in _waiting) {
      confirmed = change.apply(confirmed);
    }
    return confirmed;
  }

  void report(String key) {
    _notice = key;
    _notify();
  }

  void change(
    T Function(T) apply,
    Future<String?> Function() submit, {
    Object? field,
  }) {
    if (_disposed) return;
    final source = currentStarBridgeActivationSource;
    _waiting.add(
      _EditorChange(
        field ?? Object(),
        apply,
        () => runStarBridgeActivation<String?>(source, submit),
      ),
    );
    _notice = null;
    if (field != null) _failures.remove(field);
    _idle ??= Completer<void>();
    _notify();
    if (!_running) unawaited(_drain());
  }

  void retire() {
    _epoch++;
    _waiting.clear();
    _notice = null;
    _failures.clear();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _epoch++;
    _waiting.clear();
    _disposed = true;
    super.dispose();
  }

  Future<void> _drain() async {
    _running = true;
    while (_waiting.isNotEmpty) {
      final change = _waiting.first;
      final epoch = _epoch;
      String? error;
      try {
        error = await change.submit();
      } catch (_) {
        error = 'privacy.local.saveFailed';
      }
      if (epoch != _epoch) continue;
      _waiting.removeFirst();
      // A later successful field must not erase a different field's failure.
      if (error == null) {
        _failures.remove(change.field);
      } else {
        _failures[change.field] = error;
      }
      _notify();
    }
    _running = false;
    final idle = _idle;
    _idle = null;
    idle?.complete();
    _notify();
  }
}

class _EditorChange<T> {
  _EditorChange(this.field, this.apply, this.submit);
  final Object field;
  final T Function(T) apply;
  final Future<String?> Function() submit;
}
