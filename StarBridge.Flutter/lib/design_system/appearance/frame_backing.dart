import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tokens/color_tokens.dart';
import '../tokens/starbridge_tokens.dart';
import 'appearance_scope.dart';

/// 功能层的底衬：节日装饰可以经过任何位置，但永远在功能下面。顶栏和侧栏里的
/// 文字、数字、按钮包在这里面，装饰从后面经过时被一层边缘柔化的底色压淡，字仍然
/// 清楚。没有节日装饰时什么也不画。静态绘制，不做实时模糊，不接收点击。
class FrameBacking extends StatelessWidget {
  const FrameBacking({
    required this.child,
    this.role = SurfaceRole.chrome,
    super.key,
  });

  /// 底色跟哪个面：顶栏或侧栏。
  final SurfaceRole role;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final layers = AppearanceScope.of(context);
    final surfaces = context.tokens.surfaces;
    final active = layers.frameBackdrop != null || layers.decorations != null;
    // 有没有装饰都保持同一棵树，开关节日外观时里面的控件不重建。
    // 用户自己的背景图已经按文字对比度压过一遍，叠的节日装饰也少；底衬再浓就会
    // 在图上显出一个个方块。
    final onPicture = layers.frameBackdrop == null;
    final blur = onPicture ? 9.0 : 5.0;
    return CustomPaint(
      painter: !active
          ? null
          : role == SurfaceRole.navigation
          // 侧栏装饰本来就淡，底衬也淡，并收在侧栏里面，不露出一块块方框。
          ? FrameBackingPainter(
              surfaces.navigation.fill,
              strength: onPicture ? .12 : .45,
              side: 10,
              vertical: 2,
              blur: blur,
            )
          // 顶栏里有的控件占满整条高度；底衬只垫中间内容那一带，上沿的彩灯和
          // 整幅背景照常。
          : FrameBackingPainter(
              surfaces.chrome.fill,
              strength: onPicture ? .22 : .8,
              maxHeight: 40,
              blur: blur,
            ),
      child: child,
    );
  }
}

class FrameBackingPainter extends CustomPainter {
  const FrameBackingPainter(
    this.color, {
    this.strength = .8,
    this.side = -1,
    this.vertical = -1,
    this.maxHeight = double.infinity,
    this.blur = 5,
  });

  final Color color;

  /// 底衬的浓度：顶栏把装饰压到约两成，仍看得出它从后面经过。
  final double strength;

  /// 左右、上下向里收多少；负数是向外放。
  final double side, vertical;

  /// 底衬最高多少，超过时垂直居中。
  final double maxHeight;

  /// 边缘虚化的程度。
  final double blur;

  @override
  void paint(Canvas canvas, Size size) {
    final height = math.min(size.height - vertical * 2, maxHeight);
    if (size.width <= side * 2 || height <= 0) return;
    final rect = Rect.fromLTWH(
      side,
      (size.height - height) / 2,
      size.width - side * 2,
      height,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(10)),
      Paint()
        ..color = color.withValues(alpha: strength)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur),
    );
  }

  /// 底衬只是画出来的，点击照常落到上面的控件。
  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(FrameBackingPainter old) =>
      old.color != color ||
      old.strength != strength ||
      old.side != side ||
      old.vertical != vertical ||
      old.maxHeight != maxHeight ||
      old.blur != blur;
}
