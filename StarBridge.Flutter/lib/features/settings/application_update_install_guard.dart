import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

/// The install button appears exactly where the cancel button was, so a press
/// meant for cancelling must not restart the application and install.
class UpdateInstallGuard {
  UpdateInstallGuard() {
    HardwareKeyboard.instance.addHandler(_key);
  }

  static const window = Duration(seconds: 1);
  static final _activationKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };
  Timer? _timer;
  final _down = <int>{};
  bool _earlyPress = false, _repeating = false;
  bool get _active => _timer?.isActive ?? false;

  void hold() {
    _timer?.cancel();
    _timer = Timer(window, () {});
  }

  /// A click counts from where it began: releasing late does not install. A
  /// second finger belongs to the same press until all of them are lifted.
  Widget track(Widget child) => Listener(
    onPointerDown: (event) {
      _earlyPress = _active || (_down.isNotEmpty && _earlyPress);
      _down.add(event.pointer);
    },
    onPointerUp: (event) => _down.remove(event.pointer),
    onPointerCancel: (event) => _down.remove(event.pointer),
    child: child,
  );

  // Runs before the button sees the key.
  bool _key(KeyEvent event) {
    _repeating =
        event is KeyRepeatEvent && _activationKeys.contains(event.logicalKey);
    return false;
  }

  /// A held key never installs, however long it is held: only a new press does.
  bool blocks(InteractionSource source) =>
      _active ||
      (source == InteractionSource.pointer ? _earlyPress : _repeating);

  void dispose() {
    _timer?.cancel();
    HardwareKeyboard.instance.removeHandler(_key);
  }
}
