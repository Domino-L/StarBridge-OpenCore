final class MenuHotkeyIntent {
  const MenuHotkeyIntent(
    this.action,
    this.request,
    this.targetWindow,
    this.targetProcessId,
  );
  final String action;
  final int request, targetWindow, targetProcessId;
}

typedef MenuOpenLabels = ({
  String contextLabel,
  String returnLabel,
  String settingsLabel,
});

/// Optional: a hotkey port that also takes the menu's default-browser small
/// window (D346 A), so the shortcut closes the menu from it. Only a window
/// handle travels; 0 clears it.
abstract interface class MenuCompanionReporter {
  Future<void> companion(int request, int handle);
}

abstract interface class MenuHotkeyPort {
  void initialize(
    int Function() nextClient,
    Future<void> Function(MenuHotkeyIntent) onIntent,
    void Function() onRevoked,
  );
  Future<void> window(int request, String phase, int handle);
  void dispose();
}
