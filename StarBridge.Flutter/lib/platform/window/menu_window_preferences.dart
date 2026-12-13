import 'dart:convert';

import '../../app/menu_overlay/tools/menu_tools.dart';
import 'menu_tool_preferences_wire.dart';
import '../bridge/bridge_client_session.dart';
import 'menu_settings_read.dart';
import 'menu_toolbar_preferences.dart';
import 'menu_desktop_widgets.dart';
import 'menu_display_preferences.dart';
import 'menu_social_preferences.dart';
import 'menu_restore_preferences.dart';
import 'menu_browser_preferences.dart';
import 'menu_image_preferences.dart';
import 'menu_screenshot_preferences.dart';
import 'menu_browser_favorites.dart';

class MenuWindowPreferences {
  const MenuWindowPreferences(
    this.revision,
    this.layout,
    this.settings, {
    this.scmWebsiteRoot,
  });
  final int revision;
  final Map<String, Object?> layout, settings;

  /// D402: the SCM website root the host resolved for this region. Read-only:
  /// it travels to the menu with the presentation and is never saved.
  final String? scmWebsiteRoot;
  static const scmWebsiteRoots = {
    'https://flowcld.xyz/',
    'https://scm.flowcld.com/',
  };

  /// The same preferences with another layout (keeps [scmWebsiteRoot]).
  MenuWindowPreferences withLayout(Map<String, Object?> next) =>
      MenuWindowPreferences(
        revision,
        next,
        settings,
        scmWebsiteRoot: scmWebsiteRoot,
      );
  static final panelIds = Set<String>.unmodifiable({
    ...menuToolsById.keys,
    'settings',
  });
  static const defaults = MenuWindowPreferences(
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
  static MenuWindowPreferences? parse(Object? raw) {
    if (raw is! Map ||
        raw['revision'] is! int ||
        (raw['revision'] as int) < 0) {
      return null;
    }
    var layout = raw['layout'], settings = raw['settings'];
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
            // In memory only: encode always moves it to `tools`, so a saved
            // `settings` keeps the 0.7.3 shape.
            'browserFavorites',
          }.contains(key),
        ) ||
        layout['version'] != 1 ||
        layout['open'] is! List ||
        layout['panels'] is! List) {
      return null;
    }
    if (MenuRestorePreferences.fromSettings(settings) == null ||
        const [
          'restoreDesktop',
          'restoreAfterRestart',
          'snapWindows',
        ].any((key) => settings.containsKey(key) && settings[key] is! bool)) {
      return null;
    }
    if (settings['showClock'] is! bool ||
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
    if (settings.containsKey('browserFavorites') &&
        MenuBrowserFavorites.parse(settings['browserFavorites']) == null) {
      return null;
    }
    if (settings.containsKey('toolbar') &&
        (settings['toolbar'] == null ||
            MenuToolbarPreferences.parse(settings['toolbar']) == null)) {
      return null;
    }
    if (raw.containsKey('tools') && raw['tools'] != null) {
      final merged = decodeMenuToolPreferences(layout, settings, raw['tools']);
      if (merged == null) return null;
      layout = merged.layout;
      settings = merged.settings;
    }
    final panels = parseMenuToolPanels(layout['panels']);
    final open = parseMenuToolIds(layout['open']);
    final rawToolbar = settings['toolbar'];
    final toolbar = MenuToolbarPreferences.parse(rawToolbar);
    if (panels == null ||
        open == null ||
        (open.isNotEmpty &&
            MenuRestorePreferences.fromSettings(settings)?.remembersWindows !=
                true) ||
        toolbar == null) {
      return null;
    }
    if (rawToolbar is Map &&
        (rawToolbar['order'] as List).any(
          (id) => !toolbar.order.contains(id),
        )) {
      settings = {
        ...settings,
        'toolbar': {...rawToolbar, 'order': toolbar.order},
      };
    }
    final root = raw['scmWebsiteRoot'];
    return MenuWindowPreferences(
      raw['revision'] as int,
      Map<String, Object?>.from(layout),
      Map<String, Object?>.from(settings),
      scmWebsiteRoot: scmWebsiteRoots.contains(root) ? root as String : null,
    );
  }

  Map<String, Object?> toMap() => {
    'revision': revision,
    ...encodeMenuToolPreferences(layout, settings),
  };
  MenuWindowPreferences withSettingsPatch(Map<String, Object?> patch) {
    final next = {...settings, ...patch};
    return MenuWindowPreferences(
      revision,
      {
        ...layout,
        if (MenuRestorePreferences.fromSettings(next)?.remembersWindows != true)
          'open': <String>[],
      },
      next,
      scmWebsiteRoot: scmWebsiteRoot,
    );
  }

  /// Workspace export only contains registered windows. Keep the saved data for
  /// tools this client cannot restore.
  MenuWindowPreferences withWorkspaceLayout(Map<String, Object?> next) =>
      MenuWindowPreferences(
        revision,
        {
          ...next,
          'panels': _retainUnknown(
            layout['panels'] as List,
            next['panels'] as List,
            (row) => (row as Map)['id'],
          ),
          'open':
              MenuRestorePreferences.fromSettings(settings)?.remembersWindows ==
                  true
              ? _retainUnknown(
                  layout['open'] as List,
                  next['open'] as List,
                  (id) => id,
                )
              : <String>[],
        },
        settings,
        scmWebsiteRoot: scmWebsiteRoot,
      );

  static List<Object?> _retainUnknown(
    List previous,
    List next,
    Object? Function(Object?) id,
  ) {
    final current = next.where((row) => panelIds.contains(id(row))).iterator;
    final result = <Object?>[];
    for (final row in previous) {
      if (!panelIds.contains(id(row))) {
        result.add(row);
      } else if (current.moveNext()) {
        result.add(current.current);
      }
    }
    while (current.moveNext()) {
      result.add(current.current);
    }
    // Over the cap, drop unknown entries from the end; never a known window.
    for (
      var i = result.length - 1;
      i >= 0 && result.length > menuToolPreferenceLimit;
      i--
    ) {
      if (!panelIds.contains(id(result[i]))) result.removeAt(i);
    }
    return result;
  }

  String encode() => jsonEncode(toMap());

  /// For the menu surface: the saved document plus the read-only website root.
  String encodePresentation() =>
      jsonEncode({...toMap(), 'scmWebsiteRoot': ?scmWebsiteRoot});
}

abstract interface class MenuWindowPreferencesPort {
  Future<MenuWindowPreferences> read();
  Future<MenuWindowPreferences> save(MenuWindowPreferences value);
}

abstract interface class MenuWindowPreferencesProvider {
  MenuWindowPreferencesPort? get menuPreferences;
}

final class BridgeMenuWindowPreferences implements MenuWindowPreferencesPort {
  const BridgeMenuWindowPreferences(this.session);
  final BridgeClientSession session;
  @override
  Future<MenuWindowPreferences> read() async {
    final result = await readMenuSettings(
      session,
      'applicationPreferences.menu.get',
      payload: const {'schemaVersion': 1},
    );
    return MenuWindowPreferences.parse(result.payload) ??
        (throw const FormatException('Invalid menu preferences'));
  }

  @override
  Future<MenuWindowPreferences> save(MenuWindowPreferences value) async {
    final document = value.toMap()..remove('revision');
    final result = await session.request(
      'applicationPreferences.menu.update',
      payload: {
        'schemaVersion': 1,
        'expectedRevision': value.revision,
        ...document,
      },
      timeout: const Duration(seconds: 3),
    );
    return MenuWindowPreferences.parse(result.payload) ??
        (throw const FormatException('Invalid menu preferences'));
  }
}
