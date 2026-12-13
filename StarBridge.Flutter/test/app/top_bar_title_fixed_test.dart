import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

/// 顶栏方案 B (12-05) + D636: collapsing or opening the sidebar moves no
/// top bar pixel; only the window width decides the top bar.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(loadFonts);

  for (final size in const [Size(1440, 900), Size(1100, 760)]) {
    testWidgets('${size.width.toInt()}: sidebar toggle leaves the top bar '
        'title in place', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(size.width - 100, 500));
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
      final title = find.descendant(
        of: find.byKey(const Key('shell-title-switcher')),
        matching: find.text('首页'),
      );
      expect(title, findsOneWidget);
      final pane = find.byType(StarBridgeNavigationPane);
      expect(tester.getSize(pane).width, 224);
      final open = tester.getRect(title);
      for (final width in [60.0, 224.0]) {
        await tester.tap(find.byKey(const Key('navigation-collapse')));
        await mouse.moveTo(Offset(size.width - 100, 500));
        await tester.pump();
        for (var frame = 0; frame < 4; frame++) {
          await tester.pump(const Duration(milliseconds: 30));
          expect(tester.getRect(title), open, reason: '动画中顶栏标题不动');
        }
        await _settle(tester);
        expect(tester.getSize(pane).width, width, reason: '侧栏必须完成实际切换');
        expect(tester.getRect(title), open, reason: '切换后顶栏标题不动');
      }
      expect(tester.takeException(), isNull);
    });
  }
}
