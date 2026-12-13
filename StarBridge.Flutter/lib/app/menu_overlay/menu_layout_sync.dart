import 'dart:async';

import '../../platform/window/menu_window_preferences.dart';

Object? menuRestorableWorkspaceLayout(Object? layout) {
  if (layout case {'version': 1, 'panels': List panels, 'open': List open}) {
    if (panels.any((p) => p is! Map || p['id'] is! String) ||
        open.any((id) => id is! String)) {
      return layout;
    }
    return menuPersistentWorkspaceLayout({
      'version': 1,
      'panels': panels,
      'open': open,
    }, rememberWindows: true);
  }
  return layout;
}

Map<String, Object?> menuPersistentWorkspaceLayout(
  Map<String, Object?> layout, {
  required bool rememberWindows,
}) => {
  ...layout,
  'panels': (layout['panels'] as List)
      .where((p) => MenuWindowPreferences.panelIds.contains(p['id']))
      .toList(),
  'open': rememberWindows
      ? (layout['open'] as List)
            .where(MenuWindowPreferences.panelIds.contains)
            .toList()
      : <String>[],
};

/// Coalesces layout transfer to the primary engine. A drag reports every
/// pointer event (hundreds per second); each transfer encodes the whole
/// preference document and crosses both engines on the shared platform
/// thread. The first change is sent at once, later ones at most once per
/// [interval], and the trailing send always carries the final geometry.
final class MenuLayoutSync {
  MenuLayoutSync(
    this._send, {
    this.interval = const Duration(milliseconds: 16),
  });
  final void Function() _send;
  final Duration interval;
  Timer? _window;
  var _dirty = false;

  void changed() {
    if (_window != null) {
      _dirty = true;
      return;
    }
    _send();
    _window = Timer(interval, () {
      _window = null;
      if (!_dirty) return;
      _dirty = false;
      changed();
    });
  }

  void cancel() {
    _window?.cancel();
    _window = null;
    _dirty = false;
  }

  /// Display-only document for one opening; never contains scope IDs.
  static String payload(
    MenuWindowPreferences preferences,
    Map<String, Object?>? layout,
  ) => preferences.withWorkspaceLayout(layout ?? preferences.layout).encode();
}
