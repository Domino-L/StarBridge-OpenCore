import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_decoration_limits.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_fireworks.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_snow.dart';

/// 节日装饰要朦胧、离得远、彼此不挨着（用户 12-11）。
void main() {
  List<HolidayShape> shapes(
    CustomPainter Function(
      ShellFrameFireworksCache cache,
      void Function(HolidayShape) onShape,
    )
    build,
  ) {
    final found = <HolidayShape>[];
    final cache = ShellFrameFireworksCache();
    final recorder = ui.PictureRecorder();
    build(cache, found.add).paint(Canvas(recorder), const Size(1280, 720));
    recorder.endRecording().dispose();
    cache.dispose();
    return found;
  }

  void expectLimits(
    List<HolidayShape> found,
    double maxRadius,
    double maxOpacity,
    int seed,
  ) {
    for (var i = 0; i < found.length; i++) {
      final a = found[i];
      expect(a.radius, lessThanOrEqualTo(maxRadius), reason: 'seed $seed $a');
      expect(a.opacity, lessThanOrEqualTo(maxOpacity), reason: 'seed $seed $a');
      for (final b in found.skip(i + 1)) {
        expect(
          HolidaySpacing.gapBetween(a, b),
          greaterThanOrEqualTo(HolidaySpacing.requiredGap(a, b)),
          reason: 'seed $seed $a $b',
        );
      }
    }
  }

  testWidgets('雪花够小、够淡、彼此隔开', (t) async {
    var total = 0;
    for (var seed = 0; seed < 60; seed++) {
      final found = shapes(
        (cache, onShape) => ShellFrameSnowPainter(
          seed: seed,
          dark: seed.isEven,
          cache: cache,
          onShape: onShape,
        ),
      );
      total += found.length;
      expectLimits(
        found,
        HolidayDecorationLimits.maxFlakeRadius,
        HolidayDecorationLimits.maxFlakeOpacity,
        seed,
      );
    }
    // 间距规则不能把雪花全挤没。
    expect(total, greaterThan(60 * 2));
  });

  testWidgets('白色雪粒够小、够淡、彼此隔开、不贴文字', (t) async {
    for (var seed = 0; seed < 60; seed++) {
      final large = <HolidayShape>[];
      final grains = shapes(
        (cache, onGrain) => ShellFrameSnowPainter(
          seed: seed,
          dark: seed.isEven,
          cache: cache,
          onShape: large.add,
          onGrain: onGrain,
        ),
      );
      // 间距规则不能把雪粒全挤没。
      expect(grains.length, greaterThan(60), reason: 'seed $seed');
      for (var i = 0; i < grains.length; i++) {
        final g = grains[i];
        expect(
          g.radius,
          lessThanOrEqualTo(HolidayDecorationLimits.maxGrainRadius),
          reason: 'seed $seed $g',
        );
        expect(
          g.opacity,
          lessThanOrEqualTo(HolidayDecorationLimits.maxFlakeOpacity),
          reason: 'seed $seed $g',
        );
        expect(
          shellFrameTextZones.any(
            (z) => z
                .inflate(g.radius + HolidayDecorationLimits.grainTextClearance)
                .contains(Offset(g.x, g.y)),
          ),
          isFalse,
          reason: 'seed $seed $g',
        );
        for (final other in grains.skip(i + 1).followedBy(large)) {
          expect(
            HolidaySpacing.gapBetween(g, other),
            greaterThanOrEqualTo(HolidayDecorationLimits.grainMinGap),
            reason: 'seed $seed $g $other',
          );
        }
      }
    }
  });

  testWidgets('烟花够小、够淡、互不相叠、整朵都在画面里', (t) async {
    // 版式是选定的（D879），不套雪花的大间距，只查不相叠、不切边。
    for (var seed = 0; seed < 60; seed++) {
      for (final collapsed in [false, true]) {
        final found = shapes(
          (cache, onShape) => ShellFrameFireworksPainter(
            seed: seed,
            dark: seed.isEven,
            collapsed: collapsed,
            cache: cache,
            onShape: onShape,
          ),
        );
        expect(found.length, collapsed ? 4 : 5);
        for (var i = 0; i < found.length; i++) {
          final a = found[i];
          final why = 'seed $seed collapsed $collapsed $a';
          expect(
            a.radius,
            lessThanOrEqualTo(HolidayDecorationLimits.maxBurstRadius),
            reason: why,
          );
          expect(a.opacity, lessThanOrEqualTo(.5), reason: why);
          expect(a.x - a.radius, greaterThanOrEqualTo(0), reason: why);
          expect(a.y - a.radius, greaterThanOrEqualTo(0), reason: why);
          // 侧栏里的整朵在侧栏宽度内。
          if (a.y > HolidayDecorationLimits.topBarBand) {
            expect(
              a.x + a.radius,
              lessThanOrEqualTo(collapsed ? 60 : 224),
              reason: why,
            );
          }
          for (final other in found.skip(i + 1)) {
            expect(
              HolidaySpacing.gapBetween(a, other),
              greaterThanOrEqualTo(12),
              reason: why,
            );
          }
        }
      }
    }
  });

  testWidgets('彩灯灯泡画清楚，不套模糊', (t) async {
    final canvas = _BulbAudit();
    final cache = ShellFrameFireworksCache();
    ShellFrameSnowPainter(
      seed: 11,
      dark: true,
      cache: cache,
    ).drawContent(canvas, const Size(1280, 720));
    cache.dispose();
    expect(canvas.sharp, greaterThan(20));
    expect(canvas.blurred, 0);
  });

  test('装饰画笔的模糊一律走下限', () {
    // 底衬、压暗层和用户自己的背景图不是节日装饰图案。
    const exempt = {
      'FrameBackingPainter',
      'ShellFrameScrimPainter',
      'UserBackdropPainter',
      '_QuietBehindText',
      // 品质边框，清晰描边，不属于节日朦胧装饰。
      '_GradientFrame',
      // 榜单名次提示卡的角线和底线，清晰描边，不属于节日朦胧装饰。
      '_PlaceLines',
    };
    final rows = File(
      'test/architecture/component_guard_baseline/decoration_painters.tsv',
    ).readAsLinesSync().map((l) => l.split('\t'));
    final files = {
      for (final r in rows)
        if (r.length > 2 && r[2] == 'decoration' && !exempt.contains(r[1]))
          r[0],
    };
    expect(files, isNotEmpty);
    for (final path in files) {
      final source = File(path).readAsStringSync();
      expect(
        source,
        matches(RegExp(r'HolidayDecorationLimits\.(blur|mask)\(')),
        reason: '$path：装饰要用 HolidayDecorationLimits.blur 或 mask',
      );
      expect(
        RegExp(r'(ImageFilter|MaskFilter)\.blur\(').hasMatch(source),
        isFalse,
        reason: '$path：用 HolidayDecorationLimits.blur 或 mask，别绕过下限',
      );
    }
    expect(
      HolidayDecorationLimits.blur(0, 1),
      ui.ImageFilter.blur(
        sigmaX: HolidayDecorationLimits.minBlur,
        sigmaY: HolidayDecorationLimits.minBlur,
      ),
    );
    expect(
      HolidayDecorationLimits.mask(0, 1),
      ui.MaskFilter.blur(ui.BlurStyle.normal, HolidayDecorationLimits.minBlur),
    );
  });
}

/// 数灯泡：半径 1.8–2.4、够实的圆点；看它外面有没有模糊层。
class _BulbAudit implements Canvas {
  final _layers = <bool>[];
  int sharp = 0;
  int blurred = 0;

  @override
  void save() => _layers.add(false);

  @override
  void saveLayer(Rect? bounds, Paint paint) =>
      _layers.add(paint.imageFilter != null);

  @override
  void restore() => _layers.removeLast();

  @override
  void drawCircle(Offset c, double radius, Paint paint) {
    if (radius < 1.8 || radius > 2.4 || paint.color.a < .6) return;
    _layers.contains(true) ? blurred++ : sharp++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
