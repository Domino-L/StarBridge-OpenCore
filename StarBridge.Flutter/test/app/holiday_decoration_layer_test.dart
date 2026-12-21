import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/user_background_preference.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/design_system/appearance/frame_backing.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_backdrop.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_fireworks.dart';
import 'package:starbridge_flutter/design_system/appearance/user_backdrop.dart';
import 'package:starbridge_flutter/design_system/appearance/user_background.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance_capsule.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../support/decoration_clearance.dart';

final class _Balance implements PointsBalanceSource {
  @override
  final state = ValueNotifier<PointsBalanceState>(
    const PointsBalanceKnown(2998),
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required DateTime now,
  Size size = const Size(1280, 900),
  double dpr = 1,
  bool dark = true,
  bool collapsed = false,
  bool background = false,
}) async {
  // 框架在测试体结束时检查这个开关，所以在 _unmount 里复位。
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = size * dpr;
  addTearDown(tester.view.reset);
  final sidebar = NavigationSidebarPreference(null);
  await sidebar.save(
    NavigationSidebarSaved(
      collapsed: collapsed,
      hoverPeek:
          size.width < ShellLayoutResolver.compactMinimumWidth && !collapsed,
    ),
  );
  final preferences = InMemoryAppPreferences();
  await preferences.setAppearanceMode(
    dark ? AppearanceMode.dark : AppearanceMode.light,
  );
  final balance = _Balance();
  final focus = PointsShopFocus();
  final userBackground = UserBackgroundPreference(null);
  await userBackground.ready;
  if (background) {
    // 仓库里自带的图，不读用户文件。
    await userBackground.save(
      UserBackgroundImage(
        path: File('assets/brand/starbridge_mark_dark_surface.png')
            .absolute
            .path,
      ),
    );
  }
  addTearDown(() {
    userBackground.dispose();
    (balance.state as ValueNotifier<PointsBalanceState>).dispose();
    focus.dispose();
  });
  await tester.pumpWidget(
    ShellFrameFireworksConfig(
      seed: 742,
      child: NavigationSidebarPreferenceScope(
        preference: sidebar,
        child: PointsScope(
          balance: balance,
          focus: focus,
          child: StarBridgeApp(
            composition: AppComposition.forTest(
              shellChrome: InMemoryShellChrome(
                initial: InMemoryShellChrome.connectedProjection,
              ),
              preferences: preferences,
              windowChrome: InMemoryWindowChrome(),
            ),
            userBackground: userBackground,
            holidayCalendar: BuiltInHolidayCalendar(),
            now: () => now,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (size.width < ShellLayoutResolver.compactMinimumWidth && !collapsed) {
    NavigationCollapseScope.maybeOf(
      tester.element(find.byType(StarBridgeNavigationPane)),
    )!.onPointerInside!(true);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }
  if (background) {
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (find.byKey(const Key('user-backdrop')).evaluate().isNotEmpty) break;
    }
    expect(find.byKey(const Key('user-backdrop')), findsOneWidget);
    expect(find.byType(UserBackdropLayer), findsOneWidget);
  }
  expect(
    tester.getSize(find.byType(StarBridgeNavigationPane)).width,
    collapsed ? 60 : 224,
  );
  expect(find.byType(PointsBalanceCapsule), findsOneWidget);
  expect(find.text('2,998'), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  debugDefaultTargetPlatformOverride = null;
  expect(tester.takeException(), isNull);
}

void main() {
  for (final theme in BuiltInHolidayCalendar().themes) {
    for (final (size, dpr) in [
      (const Size(1024, 680), 1.0),
      (const Size(1280, 900), 1.0),
      (const Size(1920, 1080), 1.0),
      (const Size(1280, 900), 1.5),
    ]) {
      for (final dark in [false, true]) {
        for (final collapsed in [false, true]) {
          testWidgets(
            'G7 ${theme.id} $size DPR=$dpr dark=$dark collapsed=$collapsed',
            (tester) async {
              // 农历节日只有查表里的年份，取 2027。
              final now = theme.windowIn(2027)!.first;
              expect(BuiltInHolidayCalendar().activeOn(now)?.id, theme.id);
              await _pump(
                tester,
                now: now,
                size: size,
                dpr: dpr,
                dark: dark,
                collapsed: collapsed,
              );
              expect(
                find.byType(ShellFrameBackdropLayer),
                theme.frameBackdrop == null ? findsNothing : findsOneWidget,
              );
              expectDecorationClearance(
                tester,
                backingActive: theme.frameBackdrop != null,
              );
              await _unmount(tester);
            },
          );
        }
      }
    }
  }
  for (final dark in [false, true]) {
    for (final theme in BuiltInHolidayCalendar().themes) {
      testWidgets('G7 user background with ${theme.id} dark=$dark', (
        tester,
      ) async {
        await _pump(
          tester,
          now: theme.windowIn(2027)!.first,
          dark: dark,
          background: true,
        );
        expect(find.byType(ShellFrameBackdropLayer), findsNothing);
        expect(
          find.byKey(const Key('user-backdrop-decorations')),
          theme.frameBackdrop == null ? findsNothing : findsOneWidget,
        );
        expectDecorationClearance(
          tester,
          backingActive: theme.frameBackdrop != null,
        );
        await _unmount(tester);
      });
    }
    testWidgets('G7 user background without holiday dark=$dark', (
      tester,
    ) async {
      await _pump(
        tester,
        now: DateTime(2026, 11, 15),
        dark: dark,
        background: true,
      );
      expect(find.byKey(const Key('user-backdrop-decorations')), findsNothing);
      expectDecorationClearance(tester, backingActive: false);
      await _unmount(tester);
    });
  }
  testWidgets('G7 no holiday leaves every FrameBacking painter null', (
    tester,
  ) async {
    await _pump(tester, now: DateTime(2026, 11, 15));
    expect(find.byType(FrameBacking), findsWidgets);
    for (final element in find.byType(FrameBacking).evaluate()) {
      final paint = element.findRenderObject()! as RenderCustomPaint;
      expect(paint.painter, isNull);
    }
    expectDecorationClearance(tester, backingActive: false);
    await _unmount(tester);
  });
}
