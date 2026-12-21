import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'shell_frame_fireworks.dart';
import 'shell_frame_snow.dart';
import 'shell_frame_spring.dart';

/// 整个窗口共用的一幅外框背景：顶栏、logo 区和侧栏从同一窗口坐标取色。
/// 节日只是一个来源。以后用户背景可把本地 FileImage 分别传给 dark/light，
/// alignment 映射到 anchor、darken 映射到 scrim，再由 AppearanceLayers 优先选择。
/// 不在每个外框控件里重复 cover；内容区用自己的不透明底色覆盖图片。
@immutable
class ShellFrameBackdrop {
  const ShellFrameBackdrop({
    this.dark,
    this.light,
    this.anchor = Alignment.topLeft,
    this.scrim = const ShellFrameScrim(),
    this.randomFireworks = false,
    this.randomSnow = false,
    this.springFestival = false,
  }) : assert((dark != null && light != null) || randomSnow);

  /// ImageProvider 是图片来源接口，支持资产或将来的本地用户文件。
  /// 位图底图；圣诞这类整幅由代码绘制的背景可为 null（见 randomSnow）。
  final ImageProvider? dark;
  final ImageProvider? light;
  final Alignment anchor;
  final ShellFrameScrim scrim;

  /// 启动时随机一次的烟花层（见 ShellFrameFireworks），叠在位图上。
  final bool randomFireworks;

  /// 圣诞：底色、光斑、雪花、灯串、松枝全部由 ShellFrameSnowPainter 绘制，每次启动随机。
  final bool randomSnow;

  /// 春节：在位图上画灯笼、梅花和鞭炮（ShellFrameSpringPainter）。
  final bool springFestival;
}

/// 靠近文字的一端较浓，向外框内沿渐淡。深色用黑，浅色用白。
/// 节日图片已自行避让文字，默认无需额外遮罩。
@immutable
class ShellFrameScrim {
  const ShellFrameScrim({this.dark = 0, this.light = 0})
    : assert(dark >= 0 && dark <= 1),
      assert(light >= 0 && light <= 1);

  final double dark;
  final double light;
}

/// 只在窗口 Stack 的底层挂一次。ImageProvider/ImageCache 缓存按显示物理尺寸
/// 缩小的解码结果；无动画、定时器或轮询，窗口隐藏时不主动请求任何帧。
class ShellFrameBackdropLayer extends StatefulWidget {
  const ShellFrameBackdropLayer({
    required this.backdrop,
    required this.dark,
    required this.topBarHeight,
    required this.navigationWidth,
    super.key,
  });

  final ShellFrameBackdrop backdrop;
  final bool dark;
  final double topBarHeight;
  final double navigationWidth;

  @override
  State<ShellFrameBackdropLayer> createState() =>
      _ShellFrameBackdropLayerState();
}

class _ShellFrameBackdropLayerState extends State<ShellFrameBackdropLayer> {
  /// 每次挂载抽一次（每次启动不同），之后不变。
  final int _seed = math.Random().nextInt(0x7fffffff);
  final _cache = ShellFrameFireworksCache();

  @override
  void dispose() {
    _cache.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final backdrop = widget.backdrop, dark = widget.dark;
    final config = ShellFrameFireworksConfig.maybeOf(context);
    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final ratio = MediaQuery.devicePixelRatioOf(context);
            return Stack(
              fit: StackFit.expand,
              children: [
                if ((dark ? backdrop.dark : backdrop.light) != null)
                  Image(
                    key: const Key('shell-frame-image'),
                    image: ResizeImage(
                      (dark ? backdrop.dark : backdrop.light)!,
                      width: (constraints.maxWidth * ratio).ceil(),
                      height: (constraints.maxHeight * ratio).ceil(),
                      policy: ResizeImagePolicy.fit,
                    ),
                    fit: BoxFit.cover,
                    alignment: backdrop.anchor,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                if (backdrop.randomSnow && (config?.enabled ?? true))
                  CustomPaint(
                    painter: ShellFrameSnowPainter(
                      seed: config?.seed ?? _seed,
                      dark: dark,
                      cache: _cache,
                      devicePixelRatio: ratio,
                    ),
                  ),
                if (backdrop.randomFireworks && (config?.enabled ?? true))
                  CustomPaint(
                    painter: ShellFrameFireworksPainter(
                      seed: config?.seed ?? _seed,
                      dark: dark,
                      collapsed:
                          widget.navigationWidth <
                          ShellFrameFireworksPainter.collapsedBelowWidth,
                      cache: _cache,
                      devicePixelRatio: ratio,
                    ),
                  ),
                if (backdrop.springFestival && (config?.enabled ?? true))
                  CustomPaint(
                    painter: ShellFrameSpringPainter(
                      dark: dark,
                      collapsed:
                          widget.navigationWidth <
                          ShellFrameSpringPainter.collapsedBelowWidth,
                      cache: _cache,
                      devicePixelRatio: ratio,
                    ),
                  ),
                CustomPaint(
                  painter: ShellFrameScrimPainter(
                    color: dark ? Colors.black : Colors.white,
                    strength: dark ? backdrop.scrim.dark : backdrop.scrim.light,
                    topBarHeight: widget.topBarHeight,
                    navigationWidth: widget.navigationWidth,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 两条渐变按窗口坐标取最大浓度，交点只画一次，不产生重复遮罩的接缝。
class ShellFrameScrimPainter extends CustomPainter {
  const ShellFrameScrimPainter({
    required this.color,
    required this.strength,
    required this.topBarHeight,
    required this.navigationWidth,
  });

  final Color color;
  final double strength, topBarHeight, navigationWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (strength == 0) return;
    final top = Rect.fromLTWH(0, 0, size.width, topBarHeight);
    final side = Rect.fromLTWH(0, 0, navigationWidth, size.height);
    final colors = [
      color.withValues(alpha: strength),
      color.withValues(alpha: 0),
    ];
    // 沿 x / navigationWidth == y / topBarHeight 划分两个方向。
    // 两个方向在对角线上的 alpha 完全相等；每个像素只接受一次遮罩。
    final upper = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, topBarHeight)
      ..lineTo(navigationWidth, topBarHeight)
      ..close();
    final left = Path()
      ..moveTo(0, 0)
      ..lineTo(navigationWidth, topBarHeight)
      ..lineTo(navigationWidth, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      upper,
      Paint()
        ..isAntiAlias = false
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ).createShader(top),
    );
    canvas.drawPath(
      left,
      Paint()
        ..isAntiAlias = false
        ..shader = LinearGradient(colors: colors).createShader(side),
    );
  }

  @override
  bool shouldRepaint(ShellFrameScrimPainter oldDelegate) =>
      color != oldDelegate.color ||
      strength != oldDelegate.strength ||
      topBarHeight != oldDelegate.topBarHeight ||
      navigationWidth != oldDelegate.navigationWidth;
}

/// 浮动侧栏展开时只遮住其后面的页面绘制，不重新布局页面。
/// 页面仍保留原来的停靠缩进，图片仍只在窗口底层画一次。
/// constraints 是 AnimatedPositioned 此帧的实际页面宽度，因而收放过程中
/// 页面左边缘和侧栏宽度都用当前动画值，而非动画目标值。
class ShellFrameWorkspaceClip extends StatelessWidget {
  const ShellFrameWorkspaceClip({
    required this.enabled,
    required this.navigationWidth,
    required this.windowWidth,
    required this.child,
    super.key,
  });

  final bool enabled;
  final double navigationWidth, windowWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ClipRect(
      clipBehavior: enabled ? Clip.hardEdge : Clip.none,
      clipper: _WorkspaceClip(
        navigationWidth - (windowWidth - constraints.maxWidth),
      ),
      child: child,
    ),
  );
}

class _WorkspaceClip extends CustomClipper<Rect> {
  const _WorkspaceClip(this.left);
  final double left;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(left.clamp(0, size.width), 0, size.width, size.height);

  @override
  bool shouldReclip(_WorkspaceClip oldClipper) => left != oldClipper.left;
}
