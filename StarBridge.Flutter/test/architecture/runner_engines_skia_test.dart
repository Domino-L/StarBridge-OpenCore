import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Engine creation on Impeller blocks the platform thread (~1.4 s per engine in
// Release, 12-05), freezing the main window; Skia takes ~30 ms.
void main() {
  test('main, menu, social and tray engines run on Skia', () {
    const files = [
      'windows/runner/main.cpp',
      'windows/runner/menu_overlay_bridge.cpp',
      'windows/runner/friends_window_bridge.cpp',
      'windows/runner/tray_surface_bridge.cpp',
    ];
    for (final path in files) {
      // Code only: a commented-out call must not satisfy the guard.
      final code = File(path)
          .readAsLinesSync()
          .map((line) => line.split('//').first)
          .join('\n');
      expect(
        code,
        contains('set_impeller_switch(flutter::ImpellerSwitch::Disabled)'),
        reason:
            '$path must disable Impeller: engine creation on Impeller blocks '
            'the platform thread ~1.4 s and the main window freezes.',
      );
    }
  });
}
