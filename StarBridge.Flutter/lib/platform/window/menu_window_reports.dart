import 'menu_hotkey_port.dart';

final class MenuWindowReports {
  MenuWindowReports(this.hotkeys, this.disposed);

  final MenuHotkeyPort? hotkeys;
  final bool Function() disposed;
  Future<void> _windowStateWork = Future.value();

  Future<void> report(int request, String phase, [int handle = 0]) {
    return _windowStateWork = _windowStateWork
        .then((_) async {
          if (!disposed()) await hotkeys?.window(request, phase, handle);
        })
        .catchError((Object _) {});
  }

  /// Queued behind [report], so the Host sees "visible" before the handle.
  Future<void> companion(int request, int handle) {
    return _windowStateWork = _windowStateWork
        .then((_) async {
          if (hotkeys case final MenuCompanionReporter port when !disposed()) {
            await port.companion(request, handle);
          }
        })
        .catchError((Object _) {});
  }
}
