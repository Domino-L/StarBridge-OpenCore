import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_local_tools.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_toolbar_compact_editor.dart';
import 'package:starbridge_flutter/platform/window/menu_toolbar_preferences.dart';

import '../../features/friends/social_layout_test.dart'
    show app, size, loadFonts, capture;

/// D378 review pictures. Writes files only with STARBRIDGE_CAPTURE_SOCIAL=1;
/// otherwise each scene still has to build without errors.
void main() {
  setUpAll(loadFonts);
  // D387: the in-game 常用栏 settings with the menu's light controls.
  for (final mode in AppearanceMode.values) {
    testWidgets('menu step 3 常用栏 settings ${mode.name}', (tester) async {
      size(tester, const Size(900, 560));
      final key = GlobalKey();
      var value = const MenuToolbarPreferences(hidden: ['image']);
      await tester.pumpWidget(
        app(
          RepaintBoundary(
            key: key,
            child: Material(
              color: mode == AppearanceMode.dark
                  ? const Color(0xFA111920)
                  : const Color(0xFFFAFCFD),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SingleChildScrollView(
                  child: StatefulBuilder(
                    builder: (context, setState) => MenuToolbarCompactEditor(
                      value: value,
                      onChanged: (next) => setState(() => value = next),
                      hangarWidgetShown: true,
                      onHangarWidget: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
          mode,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'menu-step3-settings-${mode.name}');
    });
  }
  for (final mode in [AppearanceMode.dark]) {
    for (final scene in ['bottom', 'narrow', 'search', 'top']) {
      testWidgets('menu step 3 $scene ${mode.name}', (tester) async {
        final screen = scene == 'narrow' || scene == 'search'
            ? const Size(1000, 760)
            : const Size(1600, 900);
        size(tester, screen);
        final tools = MenuLocalToolsController((_, _) async => null);
        if (scene == 'top') {
          tools.settings(
            toolbar: const MenuToolbarPreferences(position: 'top'),
          );
        }
        final key = GlobalKey();
        await tester.pumpWidget(
          app(
            RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: const Color(0xFF2A2F33),
                child: MenuBridgePreview(
                  visible: true,
                  localToolsController: tools,
                  onDismiss: () {},
                ),
              ),
            ),
            mode,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('menu-tool-allTools')));
        await tester.pumpAndSettle();
        if (scene == 'search') {
          await tester.enterText(
            find.byKey(const ValueKey('menu-all-tools-search')),
            'llq',
          );
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await capture(tester, key, 'menu-step3-$scene-${mode.name}');
        await tester.pumpWidget(const SizedBox());
        tools.dispose();
      });
    }
  }
}
