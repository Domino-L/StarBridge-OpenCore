import 'package:flutter/material.dart';

import '../../design_system/styles/achievement_hall_palette.dart';
import 'achievement_points.dart';

class AchievementHallObject extends StatelessWidget {
  const AchievementHallObject({
    required this.highlighted,
    required this.quality,
    required this.lightBackground,
    required this.art,
    this.locked = false,
    super.key,
  });

  static const borderWidth = 3.0;

  final bool highlighted;
  final AchievementQuality quality;
  final bool lightBackground;
  final Widget art;
  final bool locked;
  Color get borderColor {
    final finish = finishFor(quality);
    if (locked) {
      // The quantum dashes are a gradient; its middle stop is the flat colour
      // for anything that needs one, and keeps 4.5:1 on both backgrounds.
      if (quality == AchievementQuality.red) {
        return (lightBackground
            ? AchievementHallPalette.quantumLockedFrameOnLight
            : AchievementHallPalette.quantumLockedFrame)[1];
      }
      return AchievementHallPalette(light: lightBackground)
          .lockedQualityEdge(finish, hover: highlighted);
    }
    return Color.lerp(
      lightBackground ? finish.ink : finish.frame,
      lightBackground ? finish.frame : finish.glint,
      highlighted ? .4 : 0,
    )!;
  }

  static AchievementHallFinish finishFor(AchievementQuality quality) =>
      switch (quality) {
        AchievementQuality.steel => AchievementHallPalette.steel,
        AchievementQuality.cyan => AchievementHallPalette.teal,
        AchievementQuality.gold => AchievementHallPalette.gold,
        AchievementQuality.red => AchievementHallPalette.red,
      };

  @override
  Widget build(BuildContext context) {
    final interior = Padding(
      padding: const EdgeInsets.all(borderWidth),
      child: ClipRect(child: art),
    );
    if (locked) {
      return CustomPaint(
        foregroundPainter: _DashedFrame(
          borderColor,
          gradient: quality == AchievementQuality.red
              ? (lightBackground
                    ? AchievementHallPalette.quantumLockedFrameOnLight
                    : AchievementHallPalette.quantumLockedFrame)
              : null,
          lift: highlighted && !lightBackground ? .18 : 0,
        ),
        child: interior,
      );
    }
    if (quality == AchievementQuality.red) {
      return CustomPaint(
        foregroundPainter: _GradientFrame(
          lightBackground
              ? AchievementHallPalette.quantumFrameOnLight
              : AchievementHallPalette.quantumFrame,
          lift: highlighted && !lightBackground ? .18 : 0,
        ),
        child: interior,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: interior,
    );
  }
}

// Static: no animation, so a still card costs nothing after its first paint.
class _GradientFrame extends CustomPainter {
  const _GradientFrame(this.colors, {required this.lift});

  final List<Color> colors;
  final double lift;

  @override
  void paint(Canvas canvas, Size size) {
    const width = AchievementHallObject.borderWidth;
    if (size.shortestSide <= width * 2) return;
    final rect = Offset.zero & size;
    final shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        for (final color in colors) Color.lerp(color, Colors.white, lift)!,
      ],
    ).createShader(rect);
    canvas.drawRect(
      rect.deflate(width / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = shader,
    );
  }

  @override
  bool shouldRepaint(_GradientFrame old) =>
      old.lift != lift || old.colors != colors;
}

class _DashedFrame extends CustomPainter {
  const _DashedFrame(this.color, {this.gradient, this.lift = 0});

  final Color color;
  final List<Color>? gradient;
  final double lift;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 2.0;
    if (size.shortestSide <= width) return;
    final outline = Path()..addRect((Offset.zero & size).deflate(width / 2));
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..style = PaintingStyle.stroke;
    if (gradient case final colors?) {
      paint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          for (final c in colors) Color.lerp(c, Colors.white, lift)!,
        ],
      ).createShader(Offset.zero & size);
    }
    final edge = outline.computeMetrics().first;
    final count = (edge.length / 10).ceil();
    final interval = edge.length / count;
    for (var i = 0; i < count; i++) {
      final start = (i + .2) * interval;
      canvas.drawPath(edge.extractPath(start, start + .6 * interval), paint);
    }
  }

  @override
  bool shouldRepaint(_DashedFrame oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.gradient != gradient ||
      oldDelegate.lift != lift;
}
