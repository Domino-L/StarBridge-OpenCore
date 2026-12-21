import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_newyear_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_backdrop.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_fireworks.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_snow.dart';

/// 全窗口 saveLayer+模糊只在重建那一刻算一次：录制后栅格化成 ui.Image，之后每帧贴图。
/// 尺寸、像素比、种子、明暗不变时不重建；窗口里别处重绘（侧栏宽度动画）也不重建。
void _paint(CustomPainter painter, Size size) {
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), size);
  recorder.endRecording().dispose();
}

void main() {
  for (final snow in [true, false]) {
    final name = snow ? '雪花' : '烟花';
    CustomPainter make(
      ShellFrameFireworksCache cache, {
      int seed = 5,
      bool dark = true,
      double ratio = 1,
    }) => snow
        ? ShellFrameSnowPainter(
            seed: seed,
            dark: dark,
            cache: cache,
            devicePixelRatio: ratio,
          )
        : ShellFrameFireworksPainter(
            seed: seed,
            dark: dark,
            cache: cache,
            devicePixelRatio: ratio,
          );

    test('$name：参数不变不重建，尺寸/像素比/种子/明暗变了才重建', () {
      final cache = ShellFrameFireworksCache();
      const size = Size(640, 360);
      _paint(make(cache), size);
      _paint(make(cache), size);
      _paint(make(cache), size);
      expect(cache.builds, 1);
      expect(cache.image, isNotNull);
      expect(cache.image!.width, 640);
      _paint(make(cache), const Size(800, 450));
      expect(cache.builds, 2);
      _paint(make(cache, ratio: 2), const Size(800, 450));
      expect(cache.builds, 3);
      expect(cache.image!.width, 1600, reason: '按物理像素大小栅格化');
      _paint(make(cache, ratio: 2, seed: 6), const Size(800, 450));
      expect(cache.builds, 4);
      _paint(make(cache, ratio: 2, seed: 6, dark: false), const Size(800, 450));
      expect(cache.builds, 5);
      cache.dispose();
      expect(cache.image, isNull);
    });
  }

  testWidgets('侧栏宽度动画等重绘不会让背景图重建', (tester) async {
    for (final theme in [xmasHolidayTheme, newyearHolidayTheme]) {
      final width = ValueNotifier<double>(224);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<double>(
            valueListenable: width,
            builder: (context, w, _) => SizedBox(
              width: 800,
              height: 450,
              child: ShellFrameBackdropLayer(
                backdrop: theme.frameBackdrop!,
                dark: true,
                topBarHeight: 64,
                navigationWidth: w,
              ),
            ),
          ),
        ),
      );
      ShellFrameFireworksCache cacheOf() {
        for (final paint in tester.widgetList<CustomPaint>(
          find.byType(CustomPaint),
        )) {
          final painter = paint.painter;
          if (painter is ShellFrameSnowPainter) return painter.cache;
          if (painter is ShellFrameFireworksPainter) return painter.cache;
        }
        throw StateError('no backdrop painter');
      }

      final cache = cacheOf();
      expect(cache.builds, 1);
      // 烟花有收起版式：跨过那条线换一次画法，同一版式内变宽度不重算。
      final twoLayouts = theme.id == newyearHolidayTheme.id;
      for (final (w, builds) in [
        (200.0, 1),
        (120.0, 2),
        (72.0, 2),
        (224.0, 3),
      ]) {
        width.value = w;
        await tester.pump();
        expect(
          cache.builds,
          twoLayouts ? builds : 1,
          reason: '${theme.id} $w: 宽度变化只重画遮罩',
        );
      }
      expect(cacheOf(), same(cache));
      await tester.pumpWidget(const SizedBox());
      expect(cache.image, isNull, reason: 'State 销毁时释放图片');
    }
  });
}
