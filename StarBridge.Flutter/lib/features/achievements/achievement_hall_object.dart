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
      };

  @override
  Widget build(BuildContext context) {
    final interior = Padding(
      padding: const EdgeInsets.all(borderWidth),
      child: ClipRect(child: art),
    );
    if (locked) {
      return CustomPaint(
        foregroundPainter: _DashedFrame(borderColor),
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

class _DashedFrame extends CustomPainter {
  const _DashedFrame(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 2.0;
    if (size.shortestSide <= width) return;
    final outline = Path()..addRect((Offset.zero & size).deflate(width / 2));
    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..style = PaintingStyle.stroke;
    final edge = outline.computeMetrics().first;
    final count = (edge.length / 10).ceil();
    final interval = edge.length / count;
    for (var i = 0; i < count; i++) {
      final start = (i + .2) * interval;
      canvas.drawPath(edge.extractPath(start, start + .6 * interval), paint);
    }
  }

  @override
  bool shouldRepaint(_DashedFrame oldDelegate) => oldDelegate.color != color;
}
