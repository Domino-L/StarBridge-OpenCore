import 'package:flutter/services.dart';

import '../../platform/window/menu_shortcut_settings.dart';
import '../../platform/window/surface_menu_shortcut_settings.dart';
import '../../platform/window/menu_browser_resume.dart';
import '../../platform/window/surface_menu_browser_resume.dart';
import '../../platform/window/menu_screenshot_directory.dart';
import '../../platform/window/surface_menu_screenshot_directory.dart';
import '../../platform/window/menu_exec_hangar_summary.dart';

final class MenuSurfaceToolPorts {
  MenuSurfaceToolPorts(
    MethodChannel channel,
    int opening,
    bool wanted,
    Map<dynamic, dynamic> value,
    bool Function(String flag) isCurrent,
  ) {
    shortcutSettings = wanted && value['shortcutSettings'] == true
        ? SurfaceMenuShortcutSettings(
            channel,
            opening,
            () => isCurrent('shortcutSettings'),
          )
        : null;
    hangar = wanted && value['execHangar'] == true
        ? SurfaceMenuExecHangarSummary(
            channel,
            opening,
            () => isCurrent('execHangar'),
            gameOverlayAvailable: value['execHangarGameOverlay'] == true,
          )
        : null;
    browserResume = wanted && value['browserResume'] == true
        ? SurfaceMenuBrowserResume(
            channel,
            opening,
            () => isCurrent('browserResume'),
          )
        : null;
    screenshotDirectory = wanted && value['screenshotDirectory'] == true
        ? SurfaceMenuScreenshotDirectory(
            channel,
            opening,
            () => isCurrent('screenshotDirectory'),
          )
        : null;
  }

  late final MenuShortcutSettingsPort? shortcutSettings;
  late final MenuBrowserResumePort? browserResume;
  late final MenuScreenshotDirectoryPort? screenshotDirectory;
  late final MenuExecHangarSummaryPort? hangar;
}
