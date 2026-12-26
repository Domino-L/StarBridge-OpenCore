import 'package:flutter/widgets.dart';

class PointsSparkleMark extends StatelessWidget {
  const PointsSparkleMark({required this.size, required this.color, super.key});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size(size * 1.25, size * 1.2),
      painter: _SparklePainter(color),
    ),
  );
}

class _SparklePainter extends CustomPainter {
  const _SparklePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    void star(double x, double y, double r) {
      final k = r * .16;
      path
        ..moveTo(x, y - r)
        ..quadraticBezierTo(x + k, y - k, x + r, y)
        ..quadraticBezierTo(x + k, y + k, x, y + r)
        ..quadraticBezierTo(x - k, y + k, x - r, y)
        ..quadraticBezierTo(x - k, y - k, x, y - r)
        ..close();
    }

    star(.5, .7, .5);
    star(1.025, .225, .225);
    canvas.save();
    canvas.scale(size.width / 1.25, size.height / 1.2);
    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SparklePainter old) => old.color != color;
}
