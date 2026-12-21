import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';

/// Serializes revision-based ports and coalesces waiting edits by field.
/// Owned by the account editor, rather than a route, so leaving cannot cancel
/// an acknowledged write or drop its failure notice.
class PrivacyChangeQueue extends ChangeNotifier {
  final _waiting = <String, _Change>{};
  final _values = <String, bool>{};
  final _acknowledged = <String, bool>{};
  final errors = <String, String>{};
  bool _running = false;
  int _epoch = 0;
  Completer<void>? _idle;

  bool pending(String field) => _values.containsKey(field);
  bool value(String field, bool confirmed) => _values[field] ?? confirmed;
  bool get busy => _running || _waiting.isNotEmpty;
  Future<void> get settled => _idle?.future ?? Future<void>.value();

  void reportFailure(String group, String key) {
    errors[group] = key;
    notifyListeners();
  }

  void change({
    required String field,
    required String group,
    required bool value,
    required bool Function() confirmed,
    required Future<bool> Function(bool) submit,
    required String Function() failure,
  }) {
    _values[field] = value;
    errors.remove(group);
    final source = currentStarBridgeActivationSource;
    _waiting[field] = _Change(
      group,
      value,
      confirmed,
      (next) => runStarBridgeActivation<bool>(source, () => submit(next)),
      failure,
    );
    notifyListeners();
    if (!_running) {
      _idle = Completer<void>();
      unawaited(_drain());
    }
  }

  /// Retire queued intent when the account changes; never replay it for the
  /// next owner. Domain ports independently reject late account replies.
  void retire() {
    _epoch++;
    _waiting.clear();
    _values.clear();
    _acknowledged.clear();
    errors.clear();
    notifyListeners();
  }

  Future<void> _drain() async {
    _running = true;
    while (_waiting.isNotEmpty) {
      final field = _waiting.keys.first;
      final change = _waiting.remove(field)!;
      final epoch = _epoch;
      var ok = false;
      try {
        ok = (_acknowledged[field] ?? change.confirmed()) == change.value;
        if (!ok) ok = await change.submit(change.value);
      } catch (_) {
        ok = false;
      }
      if (epoch != _epoch) continue;
      if (ok) {
        _acknowledged[field] = change.value;
        errors.remove(change.group);
      }
      if (!ok) errors[change.group] = change.failure();
      if (!_waiting.containsKey(field)) {
        _values.remove(field);
        _acknowledged.remove(field);
      }
      notifyListeners();
    }
    _running = false;
    final idle = _idle;
    _idle = null;
    idle?.complete();
    notifyListeners();
  }
}

class _Change {
  const _Change(
    this.group,
    this.value,
    this.confirmed,
    this.submit,
    this.failure,
  );
  final String group;
  final bool value;
  final bool Function() confirmed;
  final Future<bool> Function(bool) submit;
  final String Function() failure;
}
