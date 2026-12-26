import 'package:flutter/material.dart';

typedef DockLabelMetrics = ({
  String title,
  TextStyle style,
  double width,
  double lineHeight,
  int lines,
});

class MenuDockLabel extends StatelessWidget {
  const MenuDockLabel(this.metrics, {required this.lines, super.key})
    : assert(lines == 1 || lines == 2);

  final DockLabelMetrics metrics;
  final int lines;
  static const _size = 14.0;
  static const _style = TextStyle(fontSize: _size, letterSpacing: .5);

  static DockLabelMetrics measure(
    String title, {
    required double width,
    required TextStyle baseStyle,
    required TextDirection direction,
    required TextScaler scaler,
    required Locale? locale,
  }) {
    final style = baseStyle.merge(_style);
    final painter = TextPainter(
      text: TextSpan(style: style),
      textDirection: direction,
      textScaler: scaler,
      locale: locale,
      maxLines: 2,
    );
    try {
      final lineHeight = painter.preferredLineHeight;
      final fitted = _fit(title, painter, style, width);
      painter
        ..text = TextSpan(text: title, style: baseStyle.merge(fitted))
        ..ellipsis = '\u2026'
        ..layout(maxWidth: width);
      return (
        title: title,
        style: fitted,
        width: width,
        lineHeight: lineHeight,
        lines: painter.computeLineMetrics().length.clamp(1, 2),
      );
    } finally {
      painter.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: metrics.width,
    height: lines * metrics.lineHeight,
    child: Align(
      alignment: Alignment.topCenter,
      child: Text(
        metrics.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: metrics.style,
      ),
    ),
  );

  static TextStyle _fit(
    String title,
    TextPainter painter,
    TextStyle style,
    double width,
  ) {
    // Keep native line breaking for unspaced Chinese and Japanese labels.
    if (!width.isFinite ||
        (!title.contains(' ') &&
            RegExp(r'[\u3040-\u30ff\u3400-\u9fff]').hasMatch(title))) {
      return _style;
    }

    final words = title.split(' ');
    double widestWord(double size) {
      final scaled = style.copyWith(fontSize: size);
      var widest = 0.0;
      for (final word in words) {
        painter.text = TextSpan(text: word, style: scaled);
        painter.layout();
        if (painter.width > widest) widest = painter.width;
      }
      return widest;
    }

    final widest = widestWord(_size);
    if (widest <= width) return _style;

    const minimum = _size * .7;
    var size = _size * width / widest;
    // Letter spacing stays fixed, so the proportional estimate can overshoot.
    while (size > minimum) {
      final measured = widestWord(size);
      if (measured <= width) return _style.copyWith(fontSize: size);
      size = size * width / measured - .01;
    }
    return _style.copyWith(fontSize: minimum);
  }
}
