import 'desktop_windows.dart';

/// Owned by the shell. Reserve before awaiting so overlapping intent cannot
/// create a second engine. Opening remains responsible for retry/error feedback.
class AuxiliaryWindowPreparation {
  final Set<String> _preparing = {};

  Future<void> prepare(
    String route, {
    required Future<bool> Function() friends,
    required Future<bool> Function() notifications,
    required Future<bool> Function() messages,
  }) async {
    if (!shellDesktopWindows) return;
    final action = switch (route) {
      '/friends' => friends,
      '/notifications' => notifications,
      '/messages' => messages,
      _ => null,
    };
    if (action == null || !_preparing.add(route)) return;
    try {
      await action();
    } finally {
      _preparing.remove(route);
    }
  }
}
