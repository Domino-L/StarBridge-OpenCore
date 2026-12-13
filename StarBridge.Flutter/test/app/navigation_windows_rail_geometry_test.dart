import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_logo.dart';
import 'package:starbridge_flutter/features/communities/community_shortcut_row.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

final _pane = find.byType(StarBridgeNavigationPane);
final _rows = find.descendant(
  of: _pane,
  matching: find.byType(ShellNavigationItem),
);

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _start(WidgetTester t, Size logicalSize, double dpr) async {
  t.view.devicePixelRatio = dpr;
  t.view.physicalSize = logicalSize * dpr;
  addTearDown(t.view.reset);
  final preference = NavigationSidebarPreference(null);
  await preference.save(
    const NavigationSidebarSaved(collapsed: true, hoverPeek: false),
  );
  await t.pumpWidget(
    NavigationSidebarPreferenceScope(
      preference: preference,
      child: StarBridgeApp(
        composition: AppComposition.forShellReview(
          windowChrome: InMemoryWindowChrome(),
          preferences: InMemoryAppPreferences(),
        ),
      ),
    ),
  );
  await _settle(t);
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 500)),
  );
  await _settle(t);
  expect(t.getSize(_pane).width, 60);
}

Map<String, Finder> _navigationIcons(WidgetTester t) => {
  for (final row in t.widgetList<ShellNavigationItem>(_rows))
    row.descriptor.route: find.descendant(
      of: find.byWidget(row),
      matching: find.byType(StarBridgeIcon),
    ),
};

Map<String, double> _centers(WidgetTester t) {
  final icons = _navigationIcons(t);
  for (final row in t.widgetList<CommunityShortcutRow>(
    find.descendant(of: _pane, matching: find.byType(CommunityShortcutRow)),
  )) {
    icons['organization:${row.community.targetRef}'] = find.descendant(
      of: find.byWidget(row),
      matching: find.byType(CommunityLogo),
    );
  }
  icons['collapse-arrow'] = find.descendant(
    of: _pane,
    matching: find.byKey(const Key('navigation-collapse-glyph')),
  );
  return {
    for (final entry in icons.entries) entry.key: t.getCenter(entry.value).dx,
  };
}

void main() {
  setUpAll(loadFonts);

  for (final viewport in const [
    (size: Size(2000, 1088), dpr: 1.25),
    (size: Size(2000, 1088), dpr: 1.5),
    (size: Size(1440, 900), dpr: 1.0),
  ]) {
    testWidgets('Windows rail geometry ${viewport.size} DPR ${viewport.dpr}', (
      t,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await _start(t, viewport.size, viewport.dpr);

      final pane = t.widget<StarBridgeNavigationPane>(_pane);
      final primary = pane.registry
          .inRegion(NavigationRegion.primary)
          .map((descriptor) => descriptor.route)
          .toList();
      final personal = pane.registry
          .inRegion(NavigationRegion.personal)
          .map((descriptor) => descriptor.route)
          .toList();
      expect(primary, isNotEmpty);
      expect(personal, hasLength(3));
      final collapsedIcons = _navigationIcons(t);
      expect(collapsedIcons.keys, unorderedEquals([...primary, ...personal]));
      final medium = t.element(_pane).tokens.icons.medium;
      final collapsedSizes = <String, Size>{};
      for (final entry in collapsedIcons.entries) {
        expect(entry.value, findsOneWidget, reason: entry.key);
        collapsedSizes[entry.key] = t.getSize(entry.value);
        expect(
          collapsedSizes[entry.key],
          Size.square(medium),
          reason: '${entry.key}: collapsed rendered icon size',
        );
      }

      final collapsedCenters = _centers(t);
      expect(
        collapsedCenters.keys.where((key) => key.startsWith('organization:')),
        hasLength(2),
      );
      for (final entry in collapsedCenters.entries) {
        expect(
          entry.value,
          closeTo(30, 0.5),
          reason: '${entry.key}: collapsed center x',
        );
      }
      double rowWidth(String route) => t
          .getSize(
            find.descendant(of: _pane, matching: find.byKey(ValueKey(route))),
          )
          .width;
      for (final route in primary) {
        for (final personalRoute in personal) {
          expect(
            rowWidth(route),
            rowWidth(personalRoute),
            reason: '$route / $personalRoute: collapsed row width',
          );
        }
      }

      await t.tap(find.byKey(const Key('navigation-collapse')));
      await _settle(t);
      expect(t.getSize(_pane).width, 224);
      final expandedIcons = _navigationIcons(t);
      expect(expandedIcons.keys, unorderedEquals(collapsedIcons.keys));
      for (final entry in expandedIcons.entries) {
        final size = t.getSize(entry.value);
        expect(size, Size.square(medium), reason: entry.key);
        expect(size, collapsedSizes[entry.key], reason: entry.key);
      }
      // Map equality uses exact doubles: no tolerance for expansion drift.
      expect(_centers(t), collapsedCenters);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
