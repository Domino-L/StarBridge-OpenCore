import 'dart:async';
import 'dart:convert';

import '../../features/overlay_settings/overlay_workspace_models.dart';

/// Placement intents for the primary workspace, throttled to one frame while
/// dragging: a different intent, or one sent [now], goes out after the pending
/// one first.
final class MenuHudPlacementOutbox {
  MenuHudPlacementOutbox(this._onAction);

  final void Function(String key, String value) _onAction;

  /// Whether anything was sent since placement opened.
  bool edited = false;
  Timer? _timer;
  String? _key, _value;

  void send(String key, String value, {bool now = false}) {
    edited = true;
    if (_key != null && _key != key) flush();
    _key = key;
    _value = value;
    if (now) {
      flush();
      return;
    }
    _timer ??= Timer(const Duration(milliseconds: 16), flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    final key = _key, value = _value;
    _key = _value = null;
    if (key != null && value != null) _onAction(key, value);
  }

  void sendItem(OverlayWorkspaceLayoutItem item, {required bool first}) => send(
    'placeItem',
    jsonEncode({'item': item.toMap(), 'first': first}),
    now: first,
  );
}
