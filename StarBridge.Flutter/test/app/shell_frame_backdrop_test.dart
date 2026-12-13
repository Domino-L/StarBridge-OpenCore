import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_fireworks.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/design_system/appearance/appearance_layers.dart';
import 'package:starbridge_flutter/design_system/appearance/appearance_scope.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_newyear_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_halloween_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_backdrop.dart';
import 'package:starbridge_flutter/design_system/appearance/user_background.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

/// 独立参考图：直接解码资产并在窗口坐标按 cover 绘制，不调用产品背景组件。
Future<ByteData> _reference(Size size, bool dark) async {
  final data = await rootBundle.load(
    'assets/brand/holiday/newyear_chrome_${dark ? 'dark' : 'light'}.png',
  );
  // 与显示尺寸相符的等比例解码；不依赖 Image widget 的局部坐标。
  final scale = math.min(size.width / 2560, size.height / 1440);
  final codec = await ui.instantiateImageCodec(
    data.buffer.asUint8List(),
    targetWidth: (2560 * scale).round(),
    targetHeight: (1440 * scale).round(),
  );
  final frame = await codec.getNextFrame();
  final recorder = ui.PictureRecorder();
  paintImage(
    canvas: Canvas(recorder),
    rect: Offset.zero & size,
    image: frame.image,
    fit: BoxFit.cover,
    alignment: Alignment.topLeft,
    filterQuality: FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  final bytes = (await image.toByteData())!;
  image.dispose();
  picture.dispose();
  frame.image.dispose();
  codec.dispose();
  return bytes;
}

List<int> _pixel(ByteData bytes, Size size, Offset point) {
  final index = (point.dy.toInt() * size.width.toInt() + point.dx.toInt()) * 4;
  return List.generate(3, (channel) => bytes.getUint8(index + channel));
}

void main() {
  for (final dark in [true, false]) {
    testWidgets('L 形遮罩强度、角部无重复叠色 dark=$dark', (t) async {
      const size = Size(100, 80);
      final bytes = (await t.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(const Color(0xff808080), BlendMode.src);
        ShellFrameScrimPainter(
          color: dark ? Colors.black : Colors.white,
          strength: .6,
          topBarHeight: 20,
          navigationWidth: 40,
        ).paint(canvas, size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(100, 80);
        final bytes = (await image.toByteData())!;
        image.dispose();
        picture.dispose();
        return bytes;
      }))!;
      for (final point in [
        const Offset(10, 5),
        const Offset(60, 5),
        const Offset(10, 50),
        const Offset(70, 50),
      ]) {
        final alpha =
            .6 *
            math.max(
              (1 - (point.dx + .5) / 40).clamp(0, 1),
              (1 - (point.dy + .5) / 20).clamp(0, 1),
            );
        final expected = 128 * (1 - alpha) + (dark ? 0 : 255) * alpha;
        expect(
          _pixel(bytes, size, point).first,
          closeTo(expected, 2),
          reason: 'point=$point alpha=$alpha',
        );
      }
    });
  }

  test('外框来源遵循开关、日期和用户图片优先级；其他节日保持原印花', () {
    final active = AppearanceLayers(holiday: newyearHolidayTheme);
    expect(active.frameBackdrop, newyearHolidayTheme.frameBackdrop);
    expect(active.copyWith(holidayEnabled: false).frameBackdrop, isNull);
    expect(active.copyWith(clearHoliday: true).frameBackdrop, isNull);
    expect(AppearanceLayers.standard.frameBackdrop, isNull);
    expect(
      active
          .copyWith(
            userBackground: const UserBackgroundImage(path: 'local.png'),
          )
          .frameBackdrop,
      isNull,
    );
    expect(
      AppearanceLayers(holiday: xmasHolidayTheme).frameBackdrop,
      xmasHolidayTheme.frameBackdrop,
    );
    expect(xmasHolidayTheme.frameBackdrop!.randomSnow, isTrue);
    for (final holiday in [halloweenHolidayTheme]) {
      final layers = AppearanceLayers(holiday: holiday);
      expect(layers.frameBackdrop, isNull);
      for (final mode in AppearanceMode.values) {
        expect(
          layers.printFor(SurfaceRole.chrome, mode),
          holiday.printFor(mode),
        );
        expect(
          layers.printFor(SurfaceRole.navigation, mode),
          holiday.printFor(mode),
        );
      }
    }
  });

  for (final size in [
    const Size(1280, 720),
    const Size(900, 600),
    const Size(1920, 1080),
  ]) {
    for (final dark in [true, false]) {
      for (final collapsed in [false, true]) {
        testWidgets('真实外壳像素 $size dark=$dark collapsed=$collapsed', (t) async {
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = size;
          addTearDown(t.view.reset);
          final sidebar = NavigationSidebarPreference(null);
          await sidebar.save(
            NavigationSidebarSaved(
              collapsed: collapsed,
              hoverPeek: size.width == 900 && !collapsed,
            ),
          );
          final preferences = InMemoryAppPreferences();
          await preferences.setAppearanceMode(
            dark ? AppearanceMode.dark : AppearanceMode.light,
          );
          final boundary = GlobalKey();
          await t.pumpWidget(
            ShellFrameFireworksConfig(
              enabled: false,
              child: RepaintBoundary(
                key: boundary,
                child: NavigationSidebarPreferenceScope(
                  preference: sidebar,
                  child: StarBridgeApp(
                    composition: AppComposition.forTest(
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
          final pane = find.byType(StarBridgeNavigationPane);
          if (size.width == 900 && !collapsed) {
            // 窄窗保持产品的窄条规则，通过现有悬停展开路径验收浮动侧栏。
            NavigationCollapseScope.maybeOf(t.element(pane))!
                .onPointerInside!(true);
            await t.pump(const Duration(milliseconds: 600));
            await t.pumpAndSettle();
          }
          final image = t.widget<Image>(
            find.byKey(const Key('shell-frame-image')),
          );
          await t.runAsync(() => precacheImage(image.image, t.element(pane)));
          await t.pumpAndSettle();
          final tokens = t.element(pane).tokens;
          final bar = tokens.density.topBarHeight;
          final width = t.getSize(pane).width;
          expect(width, collapsed ? 60 : 224);
          final state = NavigationCollapseScope.maybeOf(t.element(pane))!;
          expect(state.hoverExpanded, size.width == 900 && !collapsed);
          if (size.width == 900) {
            expect(state.narrow, isTrue);
            expect(state.collapsed, isTrue);
            expect(state.openMode, ShellLayoutMode.compact);
            // 悬浮展开不挤动页面；必须裁掉其背后的页面，避免文字穿透。
            final clip = t.renderObject<RenderClipRect>(
              find
                  .descendant(
                    of: find.byType(ShellFrameWorkspaceClip),
                    matching: find.byType(ClipRect),
                  )
                  .first,
            );
            expect(clip.clipBehavior, Clip.hardEdge);
            final visible = clip.clipper!.getClip(clip.size);
            expect(clip.localToGlobal(visible.topLeft).dx, closeTo(width, .01));
          }
          final frame = t.getTopLeft(find.byType(ShellFrameBackdropLayer));
          expect(frame, Offset.zero);
          final expected = (await t.runAsync(() => _reference(size, dark)))!;
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final capture = (await t.runAsync(
            () => render.toImage(pixelRatio: 1),
          ))!;
          final actual = (await t.runAsync(() => capture.toByteData()))!;
          capture.dispose();
          final points = <Offset>[
            const Offset(3, 4), // logo 区空白
            const Offset(56, 4),
            const Offset(222, 4), // 品牌区边界两侧
            const Offset(226, 4),
            const Offset(244, 4), // 首页标题左侧
            Offset(size.width / 2, 4), // 标题区
            Offset(3, bar + 3), // 外框转角
            Offset(3, bar + 50), // 收起窄条/侧栏上部
            Offset(3, size.height / 2),
            Offset(3, size.height - 80), // 侧栏下部
            Offset(width - 4, size.height - 80),
            // 悬浮层越过原 60px 窄条的空白处：仍取同一窗口位图，不能透出页面。
            Offset(collapsed ? 30 : 100, bar + 3),
          ];
          for (final point in points) {
            final a = _pixel(actual, size, point);
            final e = _pixel(expected, size, point);
            for (var c = 0; c < 3; c++) {
              expect(
                (a[c] - e[c]).abs(),
                lessThanOrEqualTo(4),
                reason: '$point channel=$c actual=$a expected=$e',
              );
            }
          }
          // 相邻区块之间的亮度差必须来自原图，不能叠加材质底色台阶。
          for (final (left, right) in [(2, 3), (0, 6)]) {
            final a = _pixel(actual, size, points[left]);
            final b = _pixel(actual, size, points[right]);
            final e = _pixel(expected, size, points[left]);
            final f = _pixel(expected, size, points[right]);
            expect(
              (a.reduce((x, y) => x + y) -
                      b.reduce((x, y) => x + y) -
                      e.reduce((x, y) => x + y) +
                      f.reduce((x, y) => x + y))
                  .abs(),
              lessThanOrEqualTo(12),
            );
          }
          expect(t.binding.hasScheduledFrame, isFalse);
          // 同一个已挂载的窗口实际缩放，验证 cover 重新布局而不是沿用旧坐标。
          final resized = size.width == 1920
              ? const Size(1280, 720)
              : const Size(1920, 1080);
          t.view.physicalSize = resized;
          await t.pumpAndSettle();
          final resizedImage = t.widget<Image>(
            find.byKey(const Key('shell-frame-image')),
          );
          await t.runAsync(
            () => precacheImage(resizedImage.image, t.element(pane)),
          );
          await t.pumpAndSettle();
          final resizedExpected = (await t.runAsync(
            () => _reference(resized, dark),
          ))!;
          final resizedCapture = (await t.runAsync(
            () => render.toImage(pixelRatio: 1),
          ))!;
          final resizedActual = (await t.runAsync(
            () => resizedCapture.toByteData(),
          ))!;
          resizedCapture.dispose();
          for (final point in [
            const Offset(3, 4),
            const Offset(226, 4),
            Offset(3, resized.height - 80),
          ]) {
            final a = _pixel(resizedActual, resized, point);
            final e = _pixel(resizedExpected, resized, point);
            for (var c = 0; c < 3; c++) {
              expect(
                (a[c] - e[c]).abs(),
                lessThanOrEqualTo(4),
                reason: 'resize $resized $point actual=$a expected=$e',
              );
            }
          }
          await preferences.setHolidayAppearance(false);
          await t.pumpAndSettle();
          expect(find.byType(ShellFrameBackdropLayer), findsNothing);
          final context = t.element(pane);
          expect(
            context.frameSurfaceFill(SurfaceRole.chrome),
            context.tokens.surfaces.chrome.fill,
          );
          expect(
            context.frameSurfaceFill(SurfaceRole.navigation),
            context.tokens.surfaces.navigation.fill,
          );
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
