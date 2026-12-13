import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_fireworks.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

/// 外缘和靠里的底子要协调：除了 1px 窗口框线，最外几像素的亮度
/// 不能和往里 40–60px 差太多（深色 ≤45，浅色 ≤15）。
void main() {
  for (final dark in [true, false]) {
    for (final seed in [11, 222, 3333]) {
      testWidgets(
        'edge matches interior ${dark ? 'dark' : 'light'} seed $seed',
        (t) async {
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = const Size(1280, 720);
          addTearDown(t.view.reset);
          final sidebar = NavigationSidebarPreference(null);
          await sidebar.save(
            NavigationSidebarSaved(collapsed: false, hoverPeek: false),
          );
          final preferences = InMemoryAppPreferences();
          await preferences.setAppearanceMode(
            dark ? AppearanceMode.dark : AppearanceMode.light,
          );
          final boundary = GlobalKey();
          await t.pumpWidget(
            ShellFrameFireworksConfig(
              seed: seed,
              child: RepaintBoundary(
                key: boundary,
                child: NavigationSidebarPreferenceScope(
                  preference: sidebar,
                  child: StarBridgeApp(
                    composition: AppComposition.forTest(
                      shellChrome: InMemoryShellChrome(
                        initial: InMemoryShellChrome.connectedProjection,
                      ),
                      windowChrome: InMemoryWindowChrome(),
                      preferences: preferences,
                    ),
                    holidayCalendar: BuiltInHolidayCalendar(),
                    now: () => DateTime.utc(2027, 1, 1),
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          final image = t.widget<Image>(
            find.byKey(const Key('shell-frame-image')),
          );
          await t.runAsync(
            () => precacheImage(
              image.image,
              t.element(find.byType(StarBridgeNavigationPane)),
            ),
          );
          await t.pumpAndSettle();
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final img = (await t.runAsync(() => render.toImage(pixelRatio: 1)))!;
          final data = (await t.runAsync(
            () => img.toByteData(format: ui.ImageByteFormat.rawRgba),
          ))!;
          double luma(int x, int y) {
            final i = (y * img.width + x) * 4;
            return .2126 * data.getUint8(i) +
                .7152 * data.getUint8(i + 1) +
                .0722 * data.getUint8(i + 2);
          }

          double mean(int x0, int x1, int y0, int y1) {
            var sum = 0.0, n = 0;
            for (var y = y0; y < y1; y++) {
              for (var x = x0; x < x1; x++) {
                sum += luma(x, y);
                n++;
              }
            }
            return sum / n;
          }

          // 取 7 段行带的中位数：个别烟花落在某一段不算“一圈边”，系统性的边才算。
          final rim = <double>[], jump = <double>[];
          for (var y = 90; y < 640; y += 80) {
            rim.add((mean(2, 7, y, y + 40) - mean(40, 60, y, y + 40)).abs());
            jump.add((mean(1, 2, y, y + 40) - mean(2, 3, y, y + 40)).abs());
          }
          double median(List<double> v) => (v..sort())[v.length ~/ 2];
          expect(median(rim), lessThan(dark ? 45 : 15));
          // 1px 窗口框线之外，第 1 列不应比第 2 列更不透明或更亮（无额外半透明底）。
          expect(median(jump), lessThan(14));
        },
      );
    }
  }
}
