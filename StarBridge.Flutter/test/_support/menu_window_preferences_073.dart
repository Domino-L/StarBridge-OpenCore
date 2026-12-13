// Parser copied from 54df1082 (0.7.3).
import 'dart:convert';

import 'menu_toolbar_preferences_073.dart';

import 'package:starbridge_flutter/platform/window/menu_desktop_widgets.dart';
import 'package:starbridge_flutter/platform/window/menu_display_preferences.dart';
import 'package:starbridge_flutter/platform/window/menu_social_preferences.dart';
import 'package:starbridge_flutter/platform/window/menu_restore_preferences.dart';
import 'package:starbridge_flutter/platform/window/menu_browser_preferences.dart';
import 'package:starbridge_flutter/platform/window/menu_image_preferences.dart';
import 'package:starbridge_flutter/platform/window/menu_screenshot_preferences.dart';

class MenuWindowPreferences073 {
  const MenuWindowPreferences073(this.revision, this.layout, this.settings);
  final int revision;
  final Map<String, Object?> layout, settings;
  static const panelIds = {
    'friends',
    'comms',
    'organizations',
    'rooms',
    'hud',
    'screenshot',
    'image',
    'browser',
    'settings',
    'execHangar',
    'marketplace',
    'officialFleet',
  };
  static const defaults = MenuWindowPreferences073(
    0,
    {'version': 1, 'panels': [], 'open': []},
    {
      'showClock': true,
      'showContext': true,
      'dimming': 133 / 255,
      'restoreDesktop': false,
      'snapWindows': false,
      'widgets': {
        'hangar': true,
        'position': [.04, .18],
      },
    },
  );
  static MenuWindowPreferences073? parse(Object? raw) {
    if (raw is! Map ||
        raw['revision'] is! int ||
        (raw['revision'] as int) < 0) {
      return null;
    }
    final layout = raw['layout'], settings = raw['settings'];
    if (layout is! Map ||
        settings is! Map ||
        layout.length != 3 ||
        settings.keys.any(
          (key) => !const {
            'showClock',
            'showContext',
            'dimming',
            'restoreDesktop',
            'restoreAfterRestart',
            'restoreLastFocus',
            'safeModeNextLaunch',
            'crashRecovery',
            'snapWindows',
            'toolbar',
            'widgets',
            'display',
            'social',
            'browser',
            'image',
            'screenshot',
          }.contains(key),
        ) ||
        layout['version'] != 1 ||
        layout['open'] is! List ||
        layout['panels'] is! List) {
      return null;
    }
    final panels = layout['panels'] as List;
    final open = layout['open'] as List;
    if (MenuRestorePreferences.fromSettings(settings) == null ||
        open.length > panelIds.length ||
        open.any((id) => !panelIds.contains(id)) ||
        open.toSet().length != open.length ||
        (open.isNotEmpty &&
            MenuRestorePreferences.fromSettings(settings)?.remembersWindows !=
                true) ||
        const [
          'restoreDesktop',
          'restoreAfterRestart',
          'snapWindows',
        ].any((key) => settings.containsKey(key) && settings[key] is! bool)) {
      return null;
    }
    if (panels.length > 9 ||
        settings['showClock'] is! bool ||
        settings['showContext'] is! bool ||
        settings['dimming'] is! num) {
      return null;
    }
    final dim = settings['dimming'] as num;
    if (!dim.isFinite || dim < .3 || dim > .9) return null;
    if (MenuDisplayPreferences.fromSettings(settings) == null) return null;
    if (MenuSocialPreferences.fromSettings(settings) == null) return null;
    if (MenuBrowserPreferences.fromSettings(settings) == null) return null;
    if (MenuImagePreferences.fromSettings(settings) == null) return null;
    if (MenuScreenshotPreferences.fromSettings(settings) == null) return null;
    if (settings.containsKey('widgets') && settings['widgets'] == null ||
        MenuDesktopWidgets.parse(settings['widgets']) == null) {
      return null;
    }
    if (settings.containsKey('toolbar') &&
        (settings['toolbar'] == null ||
            MenuToolbarPreferences073.parse(settings['toolbar']) == null)) {
      return null;
    }
    final ids = <String>{};
    for (final panel in panels) {
      if (panel is! Map ||
          panel.length != 2 ||
          !panelIds.contains(panel['id']) ||
          !ids.add(panel['id'] as String)) {
        return null;
      }
      final bounds = panel['bounds'];
      if (bounds is! List || bounds.length != 4) return null;
      for (var i = 0; i < 4; i++) {
        final n = bounds[i];
        if (n is! num ||
            !n.isFinite ||
            n.abs() > 1000000 ||
            (i >= 2 && n <= 0)) {
          return null;
        }
      }
    }
    return MenuWindowPreferences073(
      raw['revision'] as int,
      Map<String, Object?>.from(layout),
      Map<String, Object?>.from(settings),
    );
  }

  Map<String, Object?> toMap() => {
    'revision': revision,
    'layout': layout,
    'settings': settings,
  };
  MenuWindowPreferences073 withSettingsPatch(Map<String, Object?> patch) {
    final next = {...settings, ...patch};
    return MenuWindowPreferences073(revision, {
      ...layout,
      if (MenuRestorePreferences.fromSettings(next)?.remembersWindows != true)
        'open': <String>[],
    }, next);
  }

  String encode() => jsonEncode(toMap());
}
