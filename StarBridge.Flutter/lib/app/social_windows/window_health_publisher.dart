import 'dart:async';

import 'window_message_health.dart';

/// Primary reception health is published only while its view is active.
final class WindowHealthPublisher {
  WindowHealthPublisher({
    required this.enabled,
    required this.current,
    required this.healthy,
    required this.publish,
  });
  final bool enabled;
  final bool Function() current, healthy;
  final void Function() publish;
  Timer? _timer;
  bool? _lastHealth;
  int _revision = 0;
  Map<String, Object?> packet(int opening, String scope) => {
    'opening': opening,
    'scope': scope,
    'revision': _revision,
    'healthy': healthy(),
    'leaseMilliseconds': WindowMessageHealth.leaseMilliseconds,
    'sentAtUtcMilliseconds': DateTime.now().millisecondsSinceEpoch,
  };
  void advance() => _revision++;

  void sync() {
    if (!current()) {
      dispose();
      return;
    }
    if (!enabled || _timer != null) return;
    _lastHealth = null;
    _publish();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _publish());
  }

  void _publish() {
    if (!current()) return;
    final value = healthy();
    if (!value && _lastHealth == false) return;
    _lastHealth = value;
    _revision++;
    publish();
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
