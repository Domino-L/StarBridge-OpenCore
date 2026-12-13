import 'chrome/shell_chrome_projection.dart';
import 'desktop_windows.dart';

/// Shared availability and copy for top-bar and programmatic social entries.
String? socialWindowDisabledReason(
  String route,
  ShellChromeProjection projection,
) {
  if (!const {'/friends', '/notifications', '/messages'}.contains(route)) {
    return null;
  }
  if (!shellDesktopWindows) return 'socialWindow.windowsOnly';
  return projection.accountSignedIn
      ? null
      : route == '/messages'
      ? 'socialWindow.chatSignInRequired'
      : 'socialWindow.signInRequired';
}
