import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../styles/holiday_newyear_palette.dart';
import 'holiday_decoration_limits.dart';

/// 外框背景上的烟花层（D879）：远处五朵，远的小而偏冷、近的大一些暖色，整朵都
/// 在画面里。落点是定好的，每次启动只小范围挪动、换射线角度，之后完全静止。
/// 底子（雾、远景、光带、散景）仍在位图里。
///
/// 按逻辑像素摆放，不随窗口放大：侧栏宽度是固定的，跟着放大就会被内容区切掉。
/// 侧栏下半那两朵贴着窗口底边；侧栏收起时换成两朵窄的。
/// 无动画、无定时器；结果缓存成图，只在尺寸、明暗、收起状态或种子变化时重画。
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

/// 一朵：中心（按 720 高的窗口定）、半径、浓度、模糊、冷暖。
typedef _Burst = ({
  double x,
  double y,
  double r,
  double alpha,
  double blur,
  bool cool,
  bool fromBottom,
});

const _topBursts = <_Burst>[
  (x: 356, y: 34, r: 22, alpha: .22, blur: 2.8, cool: true, fromBottom: false),
  (x: 484, y: 32, r: 30, alpha: .29, blur: 1.8, cool: false, fromBottom: false),
];
const _sidebarBursts = <_Burst>[
  (x: 156, y: 266, r: 48, alpha: .27, blur: 2.2, cool: false, fromBottom: false),
  (x: 176, y: 432, r: 34, alpha: .18, blur: 3.2, cool: true, fromBottom: true),
  (x: 112, y: 570, r: 64, alpha: .33, blur: 1.5, cool: false, fromBottom: true),
];
const _railBursts = <_Burst>[
  (x: 30, y: 420, r: 18, alpha: .22, blur: 2.4, cool: true, fromBottom: true),
  (x: 30, y: 486, r: 24, alpha: .30, blur: 1.6, cool: false, fromBottom: true),
];

class ShellFrameFireworksPainter extends CustomPainter {
  const ShellFrameFireworksPainter({
    required this.seed,
    required this.dark,
    required this.cache,
    this.collapsed = false,
    this.devicePixelRatio = 1,
    this.onShape,
  });

  /// 侧栏比它窄就用收起的版式。
  static const collapsedBelowWidth = 150.0;

  /// 从底边量的那几朵，坐标是照这个窗口高度定的。
  static const _designHeight = 720.0;

  /// 测试用：每画一朵烟花回报一次。
  final void Function(HolidayShape shape)? onShape;
  final int seed;
  final bool dark;
  final bool collapsed;
  final ShellFrameFireworksCache cache;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) => cache.paint(
    canvas,
    size,
    devicePixelRatio,
    ('fireworks', seed, dark, collapsed),
    _draw,
  );

  @override
  bool shouldRepaint(ShellFrameFireworksPainter old) =>
      old.seed != seed || old.dark != dark || old.collapsed != collapsed;

  void _draw(Canvas canvas, Size size) {
    final rng = math.Random(seed);
    final shift = size.height - _designHeight;
    double jitter() => (rng.nextDouble() - .5) * 8;
    for (final b in [
      ..._topBursts,
      ...collapsed ? _railBursts : _sidebarBursts,
    ]) {
      // 收起的侧栏很窄，左右不挪。
      final dx = collapsed && b.x < 100 ? 0.0 : jitter();
      final c = Offset(b.x + dx, b.y + (b.fromBottom ? shift : 0) + jitter() / 2);
      final alpha = b.alpha * (dark ? 1.0 : .85);
      onShape?.call((x: c.dx, y: c.dy, radius: b.r, opacity: alpha));
      _burst(canvas, rng, c, b.r, alpha, b.blur, b.cool);
    }
  }

  /// 中心微亮，拖尾向外渐亮再熄掉，带一点下坠。
  void _burst(
    Canvas canvas,
    math.Random rng,
    Offset c,
    double r,
    double alpha,
    double blur,
    bool cool,
  ) {
    final colors = cool
        ? (dark
              ? HolidayFireworksPalette.coolDark
              : HolidayFireworksPalette.coolLight)
        : (dark
              ? HolidayFireworksPalette.warmDark
              : HolidayFireworksPalette.warmLight);
    canvas.saveLayer(
      null,
      Paint()
        ..blendMode = dark ? BlendMode.plus : BlendMode.srcOver
        ..imageFilter = HolidayDecorationLimits.blur(blur, 1),
    );
    canvas.drawCircle(
      c,
      r * .9,
      Paint()
        ..shader = ui.Gradient.radial(c, r * .9, [
          colors[0].withValues(alpha: alpha * .18),
          colors[0].withValues(alpha: 0),
        ]),
    );
    final rays = (r * .6 + 20).round();
    final paint = Paint();
    for (var i = 0; i < rays; i++) {
      final a = (i + rng.nextDouble() * .7) * math.pi * 2 / rays;
      final len = r * (.55 + rng.nextDouble() * .45);
      final color = colors[rng.nextInt(colors.length)];
      final dots = (len * .36).round() + 5;
      for (var j = 0; j < dots; j++) {
        final t = .22 + .78 * j / dots;
        final glow = math.sin((t - .12) / .9 * math.pi).clamp(0.0, 1.0);
        final strength = alpha * (.25 + .75 * t) * glow * 1.25;
        paint.color = color.withValues(alpha: strength.clamp(0, 1).toDouble());
        canvas.drawCircle(
          c +
              Offset(
                math.cos(a) * len * t,
                math.sin(a) * len * t + r * .2 * t * t,
              ),
          .45 + r * .005 + t * .4,
          paint,
        );
      }
    }
    canvas.restore();
  }
}
