import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../styles/holiday_newyear_palette.dart';
import 'holiday_decoration_limits.dart';

/// 外框背景上的烟花层：每次启动随机一次，小范围抖动，之后完全静止。
/// 底子（雾、远景、光带、散景）仍在位图里；这里只画中景的 5 朵烟花和 2 朵清晰烟花。
/// 在 1280×720 设计坐标里布局，按和位图相同的 cover/左上锚点缩放。
/// 无动画、无定时器；结果缓存成 Picture，只在尺寸、明暗或种子变化时重画。
/// 测试用：包在应用外面，固定种子或关闭烟花层。产品里不放它，种子由外框层的 State 在
/// 挂载时抽一次（随机，每次启动不同），随该 State 销毁。
class ShellFrameFireworksConfig extends InheritedWidget {
  const ShellFrameFireworksConfig({
    required super.child,
    this.seed,
    this.enabled = true,
    super.key,
  });
  final int? seed;
  final bool enabled;

  static ShellFrameFireworksConfig? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellFrameFireworksConfig>();

  @override
  bool updateShouldNotify(ShellFrameFireworksConfig old) =>
      old.seed != seed || old.enabled != enabled;
}

/// 外框背景的栅格缓存：由外框层的 State 持有，随它销毁。
/// 录制一次 Picture 后立刻用 toImageSync 栅格化成按物理像素大小的 ui.Image，
/// 之后每帧只贴一张图；只有种子、明暗、窗口尺寸或像素比变化才重画。
/// 里面的全窗口 saveLayer 和模糊因此只在重建那一刻算一次，不进每帧合成。
class ShellFrameFireworksCache {
  ui.Image? image;
  Object? key;

  /// 重建次数（测试用：尺寸不变时不应增加）。
  int builds = 0;

  void paint(
    Canvas canvas,
    Size size,
    double devicePixelRatio,
    Object paintKey,
    void Function(Canvas canvas, Size size) draw,
  ) {
    final fullKey = (paintKey, size, devicePixelRatio);
    if (key != fullKey || image == null) {
      image?.dispose();
      final recorder = ui.PictureRecorder();
      final recording = Canvas(recorder)..scale(devicePixelRatio);
      draw(recording, size);
      final picture = recorder.endRecording();
      image = picture.toImageSync(
        math.max(1, (size.width * devicePixelRatio).ceil()),
        math.max(1, (size.height * devicePixelRatio).ceil()),
      );
      picture.dispose();
      key = fullKey;
      builds++;
    }
    final source = Rect.fromLTWH(
      0,
      0,
      image!.width.toDouble(),
      image!.height.toDouble(),
    );
    canvas.drawImageRect(
      image!,
      source,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  void dispose() {
    image?.dispose();
    image = null;
    key = null;
  }
}

enum _Where { top, left, inner }

class _Fw {
  const _Fw(
    this.where,
    this.at,
    this.size,
    this.sigma,
    this.strength,
    this.rays, {
    this.depth = 1,
    this.sharp = false,
  });
  final _Where where;

  /// 0 远（很小、很淡、蓝灰、更糊）、1 中、2 近（大而虚而淡）。
  final int depth;
  final Offset at; // 1280x720 设计坐标
  final double size, sigma, strength;
  final int rays;
  final bool sharp;
}

/// 每次启动重新挑落点：4–7 朵柔和烟花（2–4 朵贴边，其余靠内、更小更淡）
/// 加 1–2 朵清晰烟花。靠内的落在三块允许区：侧栏菜单之间、顶栏中段、logo 区下方。
List<_Fw> _plan(math.Random rng, HolidaySpacing spacing) {
  double between(double a, double b) => a + rng.nextDouble() * (b - a);
  final list = <_Fw>[];
  // 烟花之间保持距离：试 24 个位置都挨得太近就不放这一朵。很远的小朵不计。
  Offset? pick(Offset Function() make, double size, double opacity) {
    for (var i = 0; i < 24; i++) {
      final p = make();
      if (size < 16 || spacing.tryPlace(p.dx, p.dy, size / 2, opacity)) {
        return p;
      }
    }
    return null;
  }

  // 每次启动先抽一份远/中/近的配比，再给每朵抽一个层，所以不会总是同一种搭配。
  final w = [
    .25 + rng.nextDouble(),
    .5 + rng.nextDouble(),
    .1 + rng.nextDouble() * .5,
  ];
  final sum = w.reduce((x, y) => x + y);
  int depth() {
    var r = rng.nextDouble() * sum;
    for (var d = 0; d < 3; d++) {
      r -= w[d];
      if (r <= 0) return d;
    }
    return 1;
  }

  // 对数分布：lo..hi 之间小的多、大的少但每次都会出现。
  double logBetween(double lo, double hi) =>
      lo * math.pow(hi / lo, rng.nextDouble()).toDouble();

  final total = 4 + rng.nextInt(4);
  final edges = 2 + rng.nextInt(3);
  for (var i = 0; i < total; i++) {
    final d = depth();
    if (i < edges) {
      final top = rng.nextBool();
      final size = switch (d) {
        0 => logBetween(16, 30),
        1 => logBetween(30, 70),
        _ => logBetween(60, 90),
      };
      final at = pick(
        () => top
            ? Offset(between(40, 780), between(-34, 4))
            : Offset(between(-40, 6), between(90, 690)),
        size,
        .7,
      );
      final sigma = switch (d) {
        0 => between(2.8, 4),
        1 => between(.7, 2.0),
        _ => between(3, 5),
      };
      if (at == null) continue;
      list.add(
        _Fw(
          top ? _Where.top : _Where.left,
          at,
          size,
          sigma,
          between(220, 380),
          31 + rng.nextInt(60),
          depth: d,
        ),
      );
    } else {
      final zone = rng.nextInt(3);
      final size = switch (d) {
        0 => logBetween(8, 14),
        1 => logBetween(16, 32),
        _ => logBetween(40, 60),
      };
      final sigma = switch (d) {
        0 => between(2.6, 3.6),
        1 => between(1.8, 2.8),
        _ => between(4, 6),
      };
      final at = pick(
        () => switch (zone) {
          0 => Offset(between(60, 190), between(90, 640)),
          1 => Offset(between(270, 780), between(14, 44)),
          _ => Offset(between(40, 200), between(64, 120)),
        },
        size,
        .2,
      );
      if (at == null) continue;
      list.add(
        _Fw(
          _Where.inner,
          at,
          size,
          sigma,
          between(250, 330),
          18 + rng.nextInt(16),
          depth: d,
        ),
      );
    }
  }
  for (var i = 0; i < 1 + rng.nextInt(2); i++) {
    final top = rng.nextBool();
    final size = between(40, HolidayDecorationLimits.maxBurstRadius);
    final at = pick(
      () => top
          ? Offset(between(60, 760), between(-14, 2))
          : Offset(between(-12, 2), between(110, 680)),
      size,
      .55,
    );
    if (at == null) continue;
    list.add(
      _Fw(
        top ? _Where.top : _Where.left,
        at,
        size,
        0,
        1,
        50 + rng.nextInt(16),
        sharp: true,
      ),
    );
  }
  return list;
}

class ShellFrameFireworksPainter extends CustomPainter {
  const ShellFrameFireworksPainter({
    required this.seed,
    required this.dark,
    required this.cache,
    this.devicePixelRatio = 1,
    this.onShape,
  });

  /// 测试用：每放下一朵烟花回报一次。
  final void Function(HolidayShape shape)? onShape;
  final int seed;
  final bool dark;
  final ShellFrameFireworksCache cache;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    cache.paint(canvas, size, devicePixelRatio, (seed, dark), _draw);
  }

  @override
  bool shouldRepaint(ShellFrameFireworksPainter old) =>
      old.seed != seed || old.dark != dark;

  void _draw(Canvas canvas, Size size) {
    final s = math.max(size.width / 1280, size.height / 720);
    final rng = math.Random(seed);
    final plan = _plan(rng, HolidaySpacing(onShape));
    final bounds = Offset.zero & size;
    // 靠内的先画（在下），整体很淡：顶栏/侧栏文字区仍然安静。
    canvas.saveLayer(
      bounds,
      Paint()..blendMode = dark ? BlendMode.plus : BlendMode.srcOver,
    );
    for (final fw in plan.where((e) => e.where == _Where.inner)) {
      _soft1(canvas, fw, s, rng, dark ? .2 : .13);
    }
    canvas.restore();
    for (final where in [_Where.top, _Where.left]) {
      // 一层一个方向的遮罩：靠边最浓，向里渐淡，并给文字区留静。
      canvas.saveLayer(
        bounds,
        Paint()..blendMode = dark ? BlendMode.plus : BlendMode.srcOver,
      );
      for (final fw in plan.where((e) => e.where == where)) {
        fw.sharp ? _sharp1(canvas, fw, s, rng) : _soft1(canvas, fw, s, rng, 1);
      }
      canvas.drawRect(bounds, _mask(where == _Where.top, s));
      canvas.restore();
    }
  }

  Paint _mask(bool top, double s) {
    final stops = top
        ? const [0.0, 9 / 40, 17 / 40, 26 / 40, 1.0]
        : const [0.0, 8 / 100, 14 / 100, 30 / 100, 1.0];
    final extent = (top ? 40 : 100) * s;
    final alphas = top
        ? const [.7, .55, .24, .07, 0.0]
        : const [.7, .5, .22, .09, 0.0];
    return Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = ui.Gradient.linear(
        Offset.zero,
        top ? Offset(0, extent) : Offset(extent, 0),
        [for (final a in alphas) Colors.black.withValues(alpha: a)],
        stops,
      );
  }

  void _soft1(Canvas canvas, _Fw fw, double s, math.Random rng, double level) {
    final c = fw.at * s;
    final size = fw.size * s;
    final orangeG = .65 + (rng.nextDouble() - .5) * .16;
    final colors = dark
        ? fw.depth == 0
              ? HolidayFireworksPalette.farDark
              : [
                  HolidayFireworksPalette.nearDarkOrange(orangeG),
                  HolidayFireworksPalette.nearDarkRed,
                  HolidayFireworksPalette.nearDarkCream,
                ]
        : fw.depth == 0
        ? HolidayFireworksPalette.farLight
        : HolidayFireworksPalette.nearLight;
    final gain = (dark ? 1.0 : .55) * level * const [.6, 1.0, .7][fw.depth];
    canvas.saveLayer(
      null,
      Paint()..imageFilter = HolidayDecorationLimits.blur(fw.sigma, s),
    );
    void glow(double radius, double strength, Color color) {
      canvas.drawCircle(
        c,
        radius,
        Paint()
          ..shader = ui.Gradient.radial(c, radius, [
            color.withValues(alpha: (strength * gain / 255).clamp(0, 1)),
            color.withValues(alpha: 0),
          ]),
      );
    }

    glow(size * .4, fw.strength * .29, colors[0]);
    glow(size * .1, fw.strength * .42, colors[2]);
    final paint = Paint();
    for (var ray = 0; ray < fw.rays; ray++) {
      final angle = (ray + rng.nextDouble() * .7) * math.pi * 2 / fw.rays;
      final speed = size * (.65 + rng.nextDouble() * .55);
      final color = colors[rng.nextInt(3)];
      for (var j = 0; j < 40; j++) {
        final t = .12 + rng.nextDouble() * 1.03;
        final x = c.dx + math.cos(angle) * speed * t;
        final y = c.dy + math.sin(angle) * speed * t + size * .26 * t * t;
        final a = (fw.strength * (.12 + .4 * t) * gain / 255 * 1.6).clamp(0, 1);
        paint.color = color.withValues(alpha: a.toDouble());
        canvas.drawCircle(
          Offset(x, y),
          (.65 + rng.nextDouble() * .65) * s,
          paint,
        );
      }
    }
    canvas.restore();
  }

  void _sharp1(Canvas canvas, _Fw fw, double s, math.Random rng) {
    final c = fw.at * s;
    final radius = fw.size * s;
    final palette = dark
        ? HolidayFireworksPalette.sharpDark
        : HolidayFireworksPalette.sharpLight;
    final gain = dark ? .62 : .58;
    final line = Paint()..strokeCap = StrokeCap.round;
    canvas.saveLayer(
      null,
      Paint()..imageFilter = HolidayDecorationLimits.blur(1.8, s),
    );
    for (var i = 0; i < fw.rays; i++) {
      final a = (i + rng.nextDouble() * .5) * math.pi * 2 / fw.rays;
      final len = radius * (.72 + rng.nextDouble() * .28);
      line.strokeWidth = (.5 + rng.nextDouble()) * s;
      final color = palette[i % 3];
      const steps = 14;
      for (var j = 0; j < steps; j++) {
        final t = .13 + j * .87 / steps, u = .13 + (j + 1) * .87 / steps;
        final fade = math.pow(math.sin((t - .13) / .87 * math.pi), .65) * .92;
        line.color = color.withValues(
          alpha: (fade * gain).clamp(0, 1).toDouble(),
        );
        canvas.drawLine(
          c + Offset(math.cos(a), math.sin(a)) * (len * t),
          c + Offset(math.cos(a), math.sin(a)) * (len * u),
          line,
        );
      }
      canvas.drawCircle(
        c + Offset(math.cos(a), math.sin(a)) * len,
        .5 * s,
        Paint()..color = palette[2].withValues(alpha: .65),
      );
    }
    canvas.restore();
  }
}
