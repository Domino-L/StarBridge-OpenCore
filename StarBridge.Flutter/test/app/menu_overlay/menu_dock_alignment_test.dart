import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_dock.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_chrome_hint.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_dock_label.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/menu_tools.dart';
import 'package:starbridge_flutter/platform/window/menu_toolbar_preferences.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, size;

void main() {
  setUpAll(loadFonts);

  for (final locale in const [
    Locale('en', 'US'),
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
  ]) {
    for (final (density, subset) in [
      ('compact', false),
      ('standard', false),
      ('comfortable', false),
      if (locale.languageCode == 'en') ('standard', true),
    ]) {
      final scenario = subset ? 'Friends and Rooms' : 'all tools';
      testWidgets('dock alignment in $locale $density with $scenario', (
        tester,
      ) async {
        final previous = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          size(tester, const Size(1920, 1080));
          const visible = {'friends', 'rooms'};
          final tools = menuTools.where(
            (tool) => !subset || visible.contains(tool.id),
          );
          final preferences = MenuToolbarPreferences(
            density: density,
            hidden: [
              if (subset)
                for (final tool in menuTools)
                  if (!visible.contains(tool.id)) tool.id,
            ],
          );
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
                  openPanels: menuTools.map((tool) => tool.id).toSet(),
                  relayPages: const {'marketplace', 'officialFleet'},
                  preferences: preferences,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final dock = find.byKey(const ValueKey('menu-visual-dock'));
          Finder inDock(String key) => find.descendant(
            of: dock,
            matching: find.byKey(ValueKey(key)),
          );
          double iconTop(String name) => tester.getRect(
            find.descendant(
              of: inDock('menu-tool-$name'),
              matching: find.byType(MenuGlyphView),
            ),
          ).top;

          final iconTops = <double>[iconTop('allTools')];
          final dotTops = <double>[];
          for (final tool in tools) {
            final name = tool.icon.name;
            iconTops.add(iconTop(name));
            dotTops.add(tester.getRect(inDock('menu-open-$name')).top);
          }
          iconTops.sort();
          dotTops.sort();
          expect(iconTops.last - iconTops.first, lessThanOrEqualTo(.5));
          expect(dotTops.last - dotTops.first, lessThanOrEqualTo(.5));

          final labels = find.descendant(
            of: dock,
            matching: find.byType(MenuDockLabel),
          );
          expect(labels, findsNWidgets(tools.length + 1));
          if (subset) {
            expect(
              tester.widgetList<MenuDockLabel>(labels).map((w) => w.metrics.title),
              unorderedEquals(['Friends', 'Rooms', 'All tools']),
            );
          }
          final expectedLines = locale.languageCode == 'en' && !subset ? 2 : 1;
          for (var i = 0; i <= tools.length; i++) {
            final label = labels.at(i);
            final height = _lineHeight(tester.element(label)) * expectedLines;
            expect(
              tester.getSize(label).height,
              closeTo(height, .5),
              reason: tester.widget<MenuDockLabel>(label).metrics.title,
            );
          }

          if (locale.languageCode == 'en' && density == 'compact') {
            final orgs = find.descendant(of: dock, matching: find.text('Orgs'));
            expect(orgs, findsOneWidget);
            final hint = tester.widget<MenuChromeHint>(
              find.ancestor(of: orgs, matching: find.byType(MenuChromeHint)),
            );
            expect(hint.visible, isTrue);
            expect(hint.message, 'Organizations');
            final action = find.ancestor(
              of: orgs,
              matching: find.byType(BridgeMenuAction),
            );
            expect(tester.getSemantics(action).label, 'Organizations');
          }
        } finally {
          debugDefaultTargetPlatformOverride = previous;
        }
      });
    }
  }
}

double _lineHeight(BuildContext context) {
  final painter = TextPainter(
    text: TextSpan(
      style: DefaultTextStyle.of(context).style.merge(
        const TextStyle(fontSize: 14, letterSpacing: .5),
      ),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    maxLines: 1,
  );
  try {
    return painter.preferredLineHeight;
  } finally {
    painter.dispose();
  }
}
