import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../styles/holiday_xmas_palette.dart';
import 'holiday_decoration_limits.dart';
import 'shell_frame_fireworks.dart';

/// 圣诞外框背景：整幅由代码绘制（没有位图）——深/浅底色、暖色光斑、远中近三层雪花，
/// 加两件很淡的装饰：顶边/左边的一串暖色小灯，和顶栏空档里虚化的松枝。
/// 种子和 Picture 缓存由外框层的 State 持有；在 1280×720 设计坐标里布局，按 cover 缩放。
/// 无动画、无定时器；只在尺寸、明暗或种子变化时重画。
///
/// 避让：文字区（logo、标题、右侧控件、侧栏菜单）里不放近景大雪花，
/// 落进文字区的光斑和远/中景雪花亮度降到 15%（只剩一点灰尘感），其余按“靠边最浓、向里渐淡”；
/// 灯串只在最外几像素。

/// 文字区（1280×720 设计坐标），布局和测试共用。
const List<Rect> shellFrameTextZones = [
  Rect.fromLTRB(10, 17, 216, 54), // logo
  Rect.fromLTRB(236, 18, 310, 48), // 页面标题
  Rect.fromLTRB(650, 17, 1280, 56), // 右侧控件
  Rect.fromLTRB(20, 78, 216, 712), // 侧栏菜单
];

bool _inText(double x, double y, [double pad = 0]) =>
    shellFrameTextZones.any((z) => z.inflate(pad).contains(Offset(x, y)));

/// 靠边最浓、向里渐淡：顶栏和侧栏的文字区只留很淡的一点。
double _edgeFactor(double x, double y) {
  double ramp(double d, List<double> at, List<double> v) {
    if (d <= at.first) return v.first;
    for (var i = 1; i < at.length; i++) {
      if (d <= at[i]) {
        return v[i - 1] +
            (v[i] - v[i - 1]) * (d - at[i - 1]) / (at[i] - at[i - 1]);
      }
    }
    return v.last;
  }

  final top = ramp(y, const [0, 9, 20, 40, 80], const [1, .8, .45, .22, .12]);
  final left = ramp(
    x,
    const [0, 12, 30, 100, 200],
    const [1, .8, .45, .22, .12],
  );
  return math.max(top, left);
}

class ShellFrameSnowPainter extends CustomPainter {
  const ShellFrameSnowPainter({
    required this.seed,
    required this.dark,
    required this.cache,
    this.devicePixelRatio = 1,
    this.onShape,
    this.onGrain,
    this.decorationsOnly = false,
  });

  /// 测试用：每放下一个大元素回报一次。
  final void Function(HolidayShape shape)? onShape;

  /// 测试用：每放下一颗白色雪粒回报一次。
  final void Function(HolidayShape shape)? onGrain;

  /// 叠在用户自己的背景图上：只画远处雪点、六角雪花和灯串，不画底色、光斑、松枝和大雪团。
  final bool decorationsOnly;
  final int seed;
  final bool dark;
  final ShellFrameFireworksCache cache;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    cache.paint(canvas, size, devicePixelRatio, (
      seed,
      dark,
      decorationsOnly,
    ), _draw);
  }

  @override
  bool shouldRepaint(ShellFrameSnowPainter old) =>
      old.seed != seed ||
      old.dark != dark ||
      old.decorationsOnly != decorationsOnly;

  /// 不经缓存直接画，给装饰规则测试逐笔检查用。
  @visibleForTesting
  void drawContent(Canvas canvas, Size size) => _draw(canvas, size);

  void _draw(Canvas canvas, Size size) {
    final s = math.max(size.width / 1280, size.height / 720);
    final rng = math.Random(seed);
    final bounds = Offset.zero & size;
    if (!decorationsOnly) {
      canvas.drawRect(
        bounds,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(size.width * .35, size.height),
            dark
                ? HolidayXmasBackdropPalette.baseDark
                : HolidayXmasBackdropPalette.baseLight,
          ),
      );
    }
    double between(double a, double b) => a + rng.nextDouble() * (b - a);
    final spacing = HolidaySpacing(onShape, onGrain);
    // 在设计坐标里按边缘浓度做拒绝采样；avoidText 时不落在文字区里。
    Offset? sample(double floor, {bool avoidText = false}) {
      for (var i = 0; i < 40; i++) {
        final p = Offset(between(-20, 1300), between(-20, 740));
        if (avoidText && _inText(p.dx, p.dy, 6)) continue;
        if (rng.nextDouble() < math.max(floor, _edgeFactor(p.dx, p.dy))) {
          return p;
        }
      }
      return null;
    }

    // 1) 暖色光斑：模糊的琥珀、红、冷绿圆盘，贴边多、靠内很淡。
    canvas.saveLayer(
      null,
      Paint()..imageFilter = HolidayDecorationLimits.blur(7, s),
    );
    final warm = dark
        ? HolidayXmasBackdropPalette.bokehDark
        : HolidayXmasBackdropPalette.bokehLight;
    final bokehCount = decorationsOnly ? 0 : 10 + rng.nextInt(7);
    for (var i = 0; i < bokehCount; i++) {
      final p = sample(.05);
      if (p == null) continue;
      final color = warm[rng.nextDouble() < .6 ? 0 : 1 + rng.nextInt(2)];
      final r = (10 + math.pow(rng.nextDouble(), 1.6) * 46) * s;
      // 光斑盖到文字区时降到 15%：文字背后只剩一点暖色底。
      final a =
          .24 *
          (.35 + .65 * _edgeFactor(p.dx, p.dy)) *
          (_inText(p.dx, p.dy, r / s * .8) ? .15 : 1.0);
      canvas.drawCircle(
        p * s,
        r,
        Paint()..color = color.withValues(alpha: a.toDouble()),
      );
    }
    canvas.restore();

    // 2) 松枝：顶栏中段空档（标题和右侧控件之间）里挂下来的虚化剪影。
    if (!decorationsOnly) _pine(canvas, s, rng);

    // 3) 雪：远（很小、很淡、偏蓝）和中两层白色雪粒、近处大而虚的雪团。
    // 它们和六角雪花守同一套规则：带模糊、不透明度有上限、彼此隔开、不进文字区。
    final mix = [
      .6 + rng.nextDouble() * .8,
      .7 + rng.nextDouble() * .6,
      .5 + rng.nextDouble(),
    ];
    final flake = dark
        ? HolidayXmasBackdropPalette.flakeDark
        : HolidayXmasBackdropPalette.flakeLight;
    final farFlake = dark
        ? HolidayXmasBackdropPalette.farFlakeDark
        : HolidayXmasBackdropPalette.farFlakeLight;
    void layer(
      int attempts,
      double rLo,
      double rHi,
      double alpha,
      double sigma,
      Color color, {
      bool avoidText = false,
      bool grain = false,
    }) {
      final paint = Paint();
      canvas.saveLayer(
        null,
        Paint()..imageFilter = HolidayDecorationLimits.blur(sigma, s),
      );
      for (var i = 0; i < attempts; i++) {
        final p = sample(.1, avoidText: avoidText);
        if (p == null) continue;
        final r = rLo * math.pow(rHi / rLo, rng.nextDouble()).toDouble() * s;
        // 连同半径和模糊范围一起不碰文字区。
        final clearance = grain
            ? HolidayDecorationLimits.grainTextClearance
            : 9.0;
        if (avoidText && _inText(p.dx, p.dy, r / s + clearance)) continue;
        final a =
            alpha *
            (.55 + .45 * rng.nextDouble()) *
            (.3 + .7 * _edgeFactor(p.dx, p.dy)) *
            (_inText(p.dx, p.dy, r / s + 2) ? .15 : 1.0);
        final place = grain ? spacing.tryPlaceGrain : spacing.tryPlace;
        if (!place(p.dx, p.dy, r / s, a)) continue;
        paint.color = color.withValues(alpha: a.clamp(0, 1).toDouble());
        canvas.drawCircle(p * s, r, paint);
      }
      canvas.restore();
    }

    // 4) 六角雪花：远远的几朵，落在顶栏空档和贴边，不碰文字区。
    _crystals(canvas, s, rng, flake, spacing);

    // 大而虚的雪团放在雪花之后挑位置，只填离雪花远的地方。
    if (!decorationsOnly) {
      layer(
        (26 * mix[2]).round(),
        5,
        HolidayDecorationLimits.maxFlakeRadius - 1,
        .26,
        3.2,
        flake,
        avoidText: true,
      );
    }

    // 雪粒最后挑位置：只补在雪花和雪团之外的空处。
    const grainAlpha = HolidayDecorationLimits.maxFlakeOpacity;
    if (!decorationsOnly) {
      layer(
        (380 * mix[1]).round(),
        1.4,
        HolidayDecorationLimits.maxGrainRadius,
        grainAlpha,
        0,
        flake,
        avoidText: true,
        grain: true,
      );
    }
    layer(
      (900 * mix[0]).round(),
      .8,
      1.6,
      grainAlpha,
      0,
      farFlake,
      avoidText: true,
      grain: true,
    );

    // 5) 灯串：顶边一串、左边一串，贴着最外几像素，很淡。
    _lights(canvas, s, rng);
  }

  /// 几朵六角雪花，分远/中/近三层，每次启动先抽配比：远（半径 4–5）、中（6–8）、
  /// 近（8–10），都带模糊、很淡，像隔着雾。位置在顶栏标题和右侧控件之间的空档，
  /// 或最左的窄边，连半径一起避开文字区；彼此至少隔开
  /// [HolidayDecorationLimits] 规定的距离。
  void _crystals(
    Canvas canvas,
    double s,
    math.Random rng,
    Color color,
    HolidaySpacing spacing,
  ) {
    final weights = [
      .4 + rng.nextDouble(),
      .8 + rng.nextDouble(),
      .3 + rng.nextDouble() * .8,
    ];
    final sum = weights.reduce((x, y) => x + y);
    int depth() {
      var r = rng.nextDouble() * sum;
      for (var d = 0; d < 3; d++) {
        r -= weights[d];
        if (r <= 0) return d;
      }
      return 1;
    }

    const sigma = [.9, .7, 1.1];
    const alpha = [.32, .46, .30];
    final count = 3 + rng.nextInt(3) + rng.nextInt(3);
    final byDepth = <int, List<(Offset, double, double)>>{0: [], 1: [], 2: []};
    var placed = 0;
    for (var attempt = 0; attempt < 90 && placed < count; attempt++) {
      final d = depth();
      final r = switch (d) {
        0 => 4 + rng.nextDouble(),
        1 => 6 + rng.nextDouble() * 2,
        _ => 8 + rng.nextDouble() * 2,
      };
      final onTop = rng.nextDouble() < .75;
      final c = onTop
          ? Offset(318 + rng.nextDouble() * 320, 8 + rng.nextDouble() * 38)
          : Offset(2 + rng.nextDouble() * 7, 90 + rng.nextDouble() * 600);
      if (_inText(c.dx, c.dy, r + 5)) continue;
      if (!spacing.tryPlace(c.dx, c.dy, r, alpha[d])) continue;
      placed++;
      byDepth[d]!.add((c, r, rng.nextDouble() * math.pi / 3));
    }
    for (var d = 0; d < 3; d++) {
      if (byDepth[d]!.isEmpty) continue;
      canvas.saveLayer(
        null,
        Paint()..imageFilter = HolidayDecorationLimits.blur(sigma[d], s),
      );
      final paint = Paint()
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..color = color.withValues(alpha: alpha[d] * (dark ? .92 : 1));
      for (final (c, r, turn) in byDepth[d]!) {
        paint.strokeWidth =
            (d == 0
                ? .8
                : d == 1
                ? 1.1
                : 1.6) *
            s;
        for (var arm = 0; arm < 6; arm++) {
          final a = turn + arm * math.pi / 3;
          final dir = Offset(math.cos(a), math.sin(a));
          canvas.drawLine((c + dir * (r * .12)) * s, (c + dir * r) * s, paint);
          for (final t in const [.52, .78]) {
            final base = c + dir * (r * t);
            final len = r * (t == .52 ? .34 : .22);
            for (final side in const [-1.0, 1.0]) {
              final b = a + side * math.pi / 3;
              canvas.drawLine(
                base * s,
                (base + Offset(math.cos(b), math.sin(b)) * len) * s,
                paint,
              );
            }
          }
        }
      }
      canvas.restore();
    }
  }

  /// 顶栏空档（x 330–630）里 2–3 小枝，从顶边挂下 30–46px，深绿，高斯模糊。
  void _pine(Canvas canvas, double s, math.Random rng) {
    final color = dark
        ? HolidayXmasBackdropPalette.pineDark
        : HolidayXmasBackdropPalette.pineLight;
    canvas.saveLayer(
      null,
      Paint()..imageFilter = HolidayDecorationLimits.blur(.9, s),
    );
    final branches = 2 + rng.nextInt(2);
    for (var b = 0; b < branches; b++) {
      final x0 = 340 + b * (280 / branches) + rng.nextDouble() * 50;
      final len = 30 + rng.nextDouble() * 16;
      final lean = (rng.nextDouble() - .5) * .7;
      final stem = Paint()
        ..color = color.withValues(alpha: dark ? .55 : .4)
        ..strokeWidth = 1.4 * s
        ..strokeCap = StrokeCap.round;
      final end = Offset(x0 + lean * len, len);
      canvas.drawLine(Offset(x0, -2) * s, end * s, stem);
      for (var i = 0; i < 16; i++) {
        final t = .12 + i * .055;
        final c = Offset(x0 + lean * len * t, -2 + (len + 2) * t);
        final side = i.isEven ? -1.0 : 1.0;
        final spread = (1 - t) * 11 + 3;
        final tip = c + Offset(side * spread, 5 + rng.nextDouble() * 3);
        canvas.drawLine(
          c * s,
          tip * s,
          Paint()
            ..color = color.withValues(alpha: dark ? .5 : .36)
            ..strokeWidth = 1.1 * s
            ..strokeCap = StrokeCap.round,
        );
      }
    }
    canvas.restore();
  }

  /// 一条悬链线上的小灯：顶边每约 46px 一个弧、左边每约 60px 一个弧；
  /// 灯泡半径 1.4–2，外加模糊光晕。灯和线都只在 y<13 / x<9 的外沿，文字区之外。
  void _lights(Canvas canvas, double s, math.Random rng) {
    final bulbs = dark
        ? HolidayXmasBackdropPalette.lightsDark
        : HolidayXmasBackdropPalette.lightsLight;
    final wire = dark
        ? HolidayXmasBackdropPalette.wireDark
        : HolidayXmasBackdropPalette.wireLight;
    // 电线和灯泡画清楚，只有光晕是糊的（用户 12-12 选定）：它们只有一两像素，
    // 套上模糊下限会整个化开。
    final wirePaint = Paint()
      ..color = wire.withValues(alpha: dark ? .65 : .48)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9 * s;
    final points = <Offset>[];
    // 顶边：x 从 0 到 1280，y = 3 + 6 * 弧度（每个弧 46px，最低处 y≈9）。
    final phase = rng.nextDouble() * 46;
    final top = Path();
    var first = true;
    for (var x = -46.0 + phase; x < 1300; x += 2) {
      final u = ((x - phase) % 46) / 46;
      final y = 2.5 + 6.5 * math.sin(u * math.pi);
      first ? top.moveTo(x * s, y * s) : top.lineTo(x * s, y * s);
      first = false;
    }
    canvas.drawPath(top, wirePaint);
    for (var x = 23 + phase - 46; x < 1290; x += 46) {
      points.add(Offset(x, 2.5 + 6.5));
    }
    // 左边：y 从 70（logo 区之下）到 720，弧 60px，最右 x≈8。
    final phase2 = rng.nextDouble() * 60;
    final left = Path();
    first = true;
    for (var y = 66.0 + phase2 - 60; y < 730; y += 2) {
      final u = ((y - phase2) % 60) / 60;
      final x = 1.5 + 6 * math.sin(u * math.pi);
      if (y < 66) continue;
      first ? left.moveTo(x * s, y * s) : left.lineTo(x * s, y * s);
      first = false;
    }
    canvas.drawPath(left, wirePaint);
    for (var y = 66 + 30 + phase2 - 60; y < 725; y += 60) {
      if (y > 66) points.add(Offset(1.5 + 6, y));
    }
    final level = dark ? 1.0 : .85;
    // 淡光晕（模糊）+ 灯泡（清晰小点）。
    canvas.saveLayer(
      null,
      Paint()..imageFilter = HolidayDecorationLimits.blur(2.4, s),
    );
    var i = rng.nextInt(bulbs.length);
    final colors = <Color>[];
    for (final p in points) {
      final c = bulbs[i++ % bulbs.length];
      colors.add(c);
      canvas.drawCircle(
        p * s,
        5 * s,
        Paint()..color = c.withValues(alpha: .2 * level),
      );
    }
    canvas.restore();
    for (var k = 0; k < points.length; k++) {
      canvas.drawCircle(
        points[k] * s,
        (1.8 + rng.nextDouble() * .6) * s,
        Paint()..color = colors[k].withValues(alpha: .78 * level),
      );
    }
  }
}
