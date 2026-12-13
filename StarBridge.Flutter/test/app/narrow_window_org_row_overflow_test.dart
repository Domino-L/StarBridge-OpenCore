import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/features/communities/community_shortcut_row.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

/// 12-07 report from the friend-notice line: at a 940 px window the joined
/// organization rows overflowed by 2 px. A 940 window forces the 60 px rail;
/// every frame, while the window narrows and once it is narrow, must lay the
/// rows out without an overflow (an overflow fails the test).
void main() {
  setUpAll(loadFonts);

  Future<void> start(
    WidgetTester t,
    Size size, {
    bool collapsed = false,
    bool hoverPeek = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset(size.width - 100, 400));
    addTearDown(mouse.removePointer);
    final preference = NavigationSidebarPreference(null);
    await preference.save(
      NavigationSidebarSaved(collapsed: collapsed, hoverPeek: hoverPeek),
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
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  for (final (height, hoverPeek) in [
    (700.0, false),
    (900.0, false),
    (700.0, true),
    (900.0, true),
  ]) {
    testWidgets(
      '940×${height.toInt()} hoverPeek $hoverPeek: org rows never overflow',
      (t) async {
        await start(t, Size(940, height), hoverPeek: hoverPeek);
        expect(find.byType(CommunityShortcutRow), findsWidgets);
        expect(t.getSize(find.byType(StarBridgeNavigationPane)).width, 60);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      '1440→940×${height.toInt()} hoverPeek $hoverPeek: no overflow in any frame while narrowing',
      (t) async {
        await start(t, Size(1440, height), hoverPeek: hoverPeek);
        expect(find.byType(CommunityShortcutRow), findsWidgets);
        t.view.physicalSize = Size(940, height);
        for (var i = 0; i < 40; i++) {
          await t.pump(const Duration(milliseconds: 16));
          expect(t.takeException(), isNull, reason: 'frame $i');
        }
        expect(t.getSize(find.byType(StarBridgeNavigationPane)).width, 60);
        t.view.physicalSize = Size(1440, height);
        for (var i = 0; i < 40; i++) {
          await t.pump(const Duration(milliseconds: 16));
          expect(t.takeException(), isNull, reason: 'widening frame $i');
        }
      },
    );
  }
}
