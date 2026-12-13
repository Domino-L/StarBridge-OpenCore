import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/menu_tools.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icons_v2.dart';
import 'package:starbridge_flutter/platform/window/menu_tool_preferences_wire.dart';

import '../_support/menu_toolbar_preferences_073.dart';

void main() {
  test(
    'menu tool descriptors preserve the toolbar contract and resolve assets',
    () {
      final ids = menuTools.map((tool) => tool.id).toList();
      expect(ids, MenuToolbarPreferences073.ids);
      expect(ids.toSet(), hasLength(ids.length));
      expect(menuToolsById.keys, ids);
      for (final tool in menuTools) {
        expect(isMenuToolId(tool.id), isTrue, reason: tool.id);
        expect(tool.titleKey, 'menu.tools.${tool.id}');
        for (final locale in AppStrings.supportedLocales) {
          expect(
            AppStrings.resolve(locale).text(tool.titleKey),
            isNot(tool.titleKey),
          );
        }
        expect(catalogBySemantic, contains('Menu.${tool.icon.name}'));
        expect(
          tool.group.name,
          isIn(['social', 'fleetTrade', 'gameTools', 'desktopTools']),
        );
        expect(tool.keywords, isNotEmpty);
        expect(tool.keywords.every((keyword) => keyword.isNotEmpty), isTrue);
      }
    },
  );

  test('menu consumers use registry projections and no panel enum', () {
    final root = Directory('lib/app/menu_overlay');
    for (final file in root.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      expect(
        file.readAsStringSync(),
        isNot(contains('BridgePreviewPanel')),
        reason: file.path,
      );
    }
    const consumers = {
      'lib/app/menu_overlay/menu_bridge_dock.dart': 'menuToolsById',
      'lib/app/menu_overlay/menu_bridge_panel_specs.dart': 'in menuTools',
      'lib/app/menu_overlay/menu_bridge_workspace.dart': 'in menuTools',
      'lib/app/menu_overlay/menu_layout_sync.dart':
          'MenuWindowPreferences.panelIds',
      'lib/platform/window/menu_window_preferences.dart': 'menuToolsById',
      'lib/platform/window/menu_toolbar_preferences.dart': 'menuToolsById',
    };
    for (final entry in consumers.entries) {
      final source = File(entry.key).readAsStringSync();
      expect(source, contains(entry.value), reason: entry.key);
      final quoted =
          RegExp(r"'([a-z][A-Za-z0-9]*)'")
              .allMatches(source)
              .map((match) => match[1])
              .where(menuToolsById.containsKey)
              .toSet()
            // browser/image/screenshot are also settings section keys there.
            ..removeAll(
              entry.key.endsWith('menu_window_preferences.dart')
                  ? const {'browser', 'image', 'screenshot'}
                  : const <String>{},
            );
      expect(quoted.length, lessThan(3), reason: entry.key);
    }
  });
}
