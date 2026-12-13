import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_logo.dart';
import 'package:starbridge_flutter/features/communities/community_shortcut_row.dart';
import 'package:starbridge_flutter/features/communities/community_shortcuts_all_row.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

/// D636 (12-06 用户定): on the collapsed rail a name hint sits to the right
/// of the sidebar, vertically centred on its icon, and never covers the
/// next icon. Measured, not eyeballed.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(loadFonts);

  testWidgets(
    'collapsed rail names sit beside the sidebar, centred on the icon',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1200, 500));
      addTearDown(mouse.removePointer);
      await tester.pumpWidget(
        NavigationSidebarPreferenceScope(
          preference: NavigationSidebarPreference(null),
          child: StarBridgeApp(
            composition: AppComposition.forShellReview(
              windowChrome: InMemoryWindowChrome(),
              preferences: InMemoryAppPreferences(),
            ),
          ),
        ),
      );
      await _settle(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('navigation-collapse')));
      await mouse.moveTo(const Offset(1200, 500));
      await _settle(tester);

      final strings = AppStrings.of(
        tester.element(find.byType(Scaffold).first),
      );
      final sidebar = tester.getRect(find.byType(StarBridgeNavigationPane));
      final items = tester
          .widgetList<ShellNavigationItem>(find.byType(ShellNavigationItem))
          .where((item) => item.descriptor.attentionDetail == null)
          .toList();
      expect(items, isNotEmpty);
      for (final item in items) {
        final label = strings.text(item.descriptor.labelKey);
        final icon = tester.getRect(
          find
              .descendant(
                of: find.byWidget(item),
                matching: find.byType(StarBridgeIcon),
              )
              .first,
        );
        await mouse.moveTo(icon.center);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        // The rail shows no labels collapsed, so the only text is the hint.
        final texts = find.textContaining(label);
        expect(texts, findsWidgets, reason: '$label hint did not show');
        final hint = tester.getRect(texts.last);
        expect(
          hint.left,
          greaterThan(sidebar.right),
          reason: '$label hint must start past the sidebar edge',
        );
        expect(
          (hint.center.dy - icon.center.dy).abs(),
          lessThan(0.5),
          reason: '$label hint must be centred on its icon',
        );
        await mouse.moveTo(const Offset(1200, 500));
        await _settle(tester);
      }

      // Joined organizations: same rule as the destinations (D636).
      final rows = tester
          .widgetList<CommunityShortcutRow>(find.byType(CommunityShortcutRow))
          .toList();
      expect(rows, isNotEmpty);
      for (final row in rows) {
        final name = row.community.name;
        final logo = tester.getRect(
          find
              .descendant(
                of: find.byWidget(row),
                matching: find.byType(CommunityLogo),
              )
              .first,
        );
        await mouse.moveTo(logo.center);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final texts = find.textContaining(name);
        expect(texts, findsWidgets, reason: '$name hint did not show');
        final hint = tester.getRect(texts.last);
        expect(
          hint.left,
          greaterThan(sidebar.right),
          reason: '$name hint must start past the sidebar edge',
        );
        expect(
          (hint.center.dy - logo.center.dy).abs(),
          lessThan(0.5),
          reason: '$name hint must be centred on its logo',
        );
        await mouse.moveTo(const Offset(1200, 500));
        await _settle(tester);
      }

      final toggle = find.byKey(const Key('navigation-collapse'));
      await mouse.moveTo(tester.getCenter(toggle));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final hint = tester.getRect(
        find.text(strings.text('navigation.expand')).last,
      );
      expect(hint.left, greaterThan(sidebar.right));
      expect(
        (hint.center.dy - tester.getCenter(toggle).dy).abs(),
        lessThan(0.5),
      );
      await mouse.moveTo(const Offset(1200, 500));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('collapsed all-organizations row hint sits beside the rail', (
    tester,
  ) async {
    const locale = Locale('zh', 'CN');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 500));
    addTearDown(mouse.removePointer);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          locale,
        ),
        home: Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                key: const Key('rail'),
                width: 60,
                child: Padding(
                  // Away from the window top, where hints are kept inside.
                  padding: const EdgeInsets.fromLTRB(8, 300, 8, 0),
                  child: CommunityShortcutsAllRow(
                    count: 12,
                    iconOnly: true,
                    onActivate: (_, _) {},
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await _settle(tester);
    final rail = tester.getRect(find.byKey(const Key('rail')));
    final icon = tester.getRect(
      find.descendant(
        of: find.byKey(const Key('community-shortcuts-all')),
        matching: find.byType(StarBridgeIcon),
      ),
    );
    await mouse.moveTo(icon.center);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final label = AppStrings.of(tester.element(find.byType(Scaffold)))
        .text('communities.allOrganizations')
        .replaceAll('{count}', '12');
    final hint = tester.getRect(find.text(label).last);
    expect(hint.left, greaterThan(rail.right));
    expect((hint.center.dy - icon.center.dy).abs(), lessThan(0.5));
    await mouse.moveTo(const Offset(600, 500));
    await _settle(tester);
    expect(tester.takeException(), isNull);
  });
}
