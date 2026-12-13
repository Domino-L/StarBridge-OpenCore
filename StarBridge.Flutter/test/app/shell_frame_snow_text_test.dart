import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_fireworks.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_snow.dart';

/// 圣诞外框背景不能压住文字：只画背景层（不含 UI），在 1280×720 上对 40 个种子统计
/// 文字区（logo、标题、右侧控件、侧栏菜单）里背景最亮/最暗的像素，
/// 和主/次文字色的最坏对比度（WCAG）都要够。
double _lum(int r, int g, int b) {
  double c(int v) {
    final x = v / 255;
    return x <= .03928
        ? x / 12.92
        : math.pow((x + .055) / 1.055, 2.4).toDouble();
  }

  return .2126 * c(r) + .7152 * c(g) + .0722 * c(b);
}

double _contrast(double a, double b) {
  final hi = math.max(a, b), lo = math.min(a, b);
  return (hi + .05) / (lo + .05);
}

void main() {
  for (final dark in [true, false]) {
    test('文字区最坏对比度 ${dark ? '深色' : '浅色'}', () async {
      // 主/次文字色（界面里实际使用的近似值）。
      final primary = dark ? _lum(222, 230, 240) : _lum(28, 38, 52);
      final secondary = dark ? _lum(150, 162, 178) : _lum(92, 104, 120);
      var worstPrimary = 99.0, worstSecondary = 99.0, worstCover = 0.0;
      var absPrimary = 99.0, absSecondary = 99.0;
      for (var seed = 1; seed <= 40; seed++) {
        final recorder = ui.PictureRecorder();
        ShellFrameSnowPainter(
          seed: seed * 7919,
          dark: dark,
          cache: ShellFrameFireworksCache(),
        ).paint(Canvas(recorder), const Size(1280, 720));
        final image = await recorder.endRecording().toImage(1280, 720);
        final data = (await image.toByteData())!;
        // 文字区里相对“无雪”底色（取区域中位亮度）明显变亮/变暗的像素占比。
        for (final zone in shellFrameTextZones) {
          final lums = <double>[];
          var worst = dark ? 0.0 : 9.0;
          for (
            var y = zone.top.floor();
            y < zone.bottom.ceil() && y < 720;
            y++
          ) {
            for (
              var x = zone.left.floor();
              x < zone.right.ceil() && x < 1280;
              x++
            ) {
              final i = (y * 1280 + x) * 4;
              final l = _lum(
                data.getUint8(i),
                data.getUint8(i + 1),
                data.getUint8(i + 2),
              );
              lums.add(l);
              worst = dark ? math.max(worst, l) : math.min(worst, l);
            }
          }
          final sorted = [...lums]..sort();
          final base = sorted[sorted.length ~/ 2];
          final changed =
              lums.where((l) => (l - base).abs() > .02).length / lums.length;
          worstCover = math.max(worstCover, changed);
          absPrimary = math.min(absPrimary, _contrast(primary, worst));
          absSecondary = math.min(absSecondary, _contrast(secondary, worst));
          worstPrimary = math.min(
            worstPrimary,
            _contrast(primary, worst) / _contrast(primary, base),
          );
          worstSecondary = math.min(
            worstSecondary,
            _contrast(secondary, worst) / _contrast(secondary, base),
          );
        }
        image.dispose();
      }
      // ignore: avoid_print
      print(
        '${dark ? 'dark' : 'light'}: primary contrast kept ${(worstPrimary * 100).toStringAsFixed(0)}% (worst of 40 seeds), '
        'secondary ${(worstSecondary * 100).toStringAsFixed(0)}%, '
        'absolute worst primary ${absPrimary.toStringAsFixed(1)}:1, secondary ${absSecondary.toStringAsFixed(1)}:1, '
        'max changed-pixel share ${(worstCover * 100).toStringAsFixed(2)}%',
      );
      // 40 个种子里最坏的一个像素：主文字仍高于 7:1，次文字高于 3.5:1。
      expect(absPrimary, greaterThan(7));
      expect(absSecondary, greaterThan(3.5));
    });
  }
}
