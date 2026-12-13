import 'package:flutter/widgets.dart';

import 'icon_semantic.dart';
import 'starbridge_icon.dart';

/// The small "muted" mark after an organization name: the design system's
/// notifications glyph with a diagonal slash (待办 59). Feature code uses this
/// instead of picking a raw platform icon.
class StarBridgeMutedMark extends StatelessWidget {
  const StarBridgeMutedMark({
    required this.size,
    required this.color,
    this.semanticLabel,
    super.key,
  });

  final double size;
  final Color color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel,
    excludeSemantics: true,
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(
        foregroundPainter: _SlashPainter(color),
        child: StarBridgeIcon(
          StarBridgeIconSemantic.notifications,
          size: size,
          color: color,
        ),
      ),
    ),
  );
}

class _SlashPainter extends CustomPainter {
  const _SlashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(
      Offset(size.width * 0.12, size.height * 0.12),
      Offset(size.width * 0.88, size.height * 0.88),
      Paint()
        ..color = color
        ..strokeWidth = (size.shortestSide / 10).clamp(1, 2)
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_SlashPainter oldDelegate) => oldDelegate.color != color;
}
