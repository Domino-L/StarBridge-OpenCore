import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_dock.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/menu_tools.dart';
import 'package:starbridge_flutter/platform/window/menu_toolbar_preferences.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, size;

void main() {
  setUpAll(loadFonts);

  testWidgets('dock labels keep whole words and show every letter', (
    tester,
  ) async {
    size(tester, const Size(1920, 1080));
    final errors = <String>[];
    final letter = RegExp('[a-zA-Z]');
    for (final locale in const [
      Locale('zh', 'CN'),
      Locale('zh', 'TW'),
      Locale('en', 'US'),
    ]) {
      for (final density in ['compact', 'standard', 'comfortable']) {
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: AppStrings.supportedLocales,
            localizationsDelegates: const [
              AppStringsDelegate(),
              ...GlobalMaterialLocalizations.delegates,
            ],
            theme: buildMenuOverlayTheme(locale),
            home: Scaffold(
              body: BridgePreviewDock(
                selected: null,
                onToggle: (_) {},
                relayPages: const {'marketplace', 'officialFleet'},
                preferences: MenuToolbarPreferences(density: density),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final dock = find.byKey(const ValueKey('menu-visual-dock'));
        final strings = AppStrings.of(tester.element(dock));
        for (final key in [
          for (final tool in menuTools) tool.titleKey,
          'menu.allTools.title',
        ]) {
          final title =
              locale.languageCode == 'en' &&
                  density == 'compact' &&
                  key == 'menu.tools.organizations'
              ? 'Orgs'
              : strings.text(key);
          final label = find.descendant(of: dock, matching: find.text(title));
          final paragraph = tester.renderObject<RenderParagraph>(label);
          final where = '$locale $density "$title"';
          // An ellipsized suffix has no selection boxes for its hidden glyphs.
          double? previousTop;
          for (var i = 0; i < title.length; i++) {
            final boxes = paragraph.getBoxesForSelection(
              TextSelection(baseOffset: i, extentOffset: i + 1),
            );
            if (boxes.isEmpty) {
              if (title[i].trim().isNotEmpty) errors.add('$where missing $i');
              continue;
            }
            final top = boxes.first.top;
            if (previousTop != null &&
                top != previousTop &&
                letter.hasMatch(title[i - 1]) &&
                letter.hasMatch(title[i])) {
              errors.add('$where split at $i');
            }
            previousTop = top;
          }
        }
      }
    }
    expect(errors, isEmpty);
  });
}
