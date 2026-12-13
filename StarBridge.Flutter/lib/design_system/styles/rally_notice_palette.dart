import 'package:flutter/material.dart';

import '../tokens/starbridge_tokens.dart';

class RallyNoticePalette {
  const RallyNoticePalette({
    required this.surface,
    required this.title,
    required this.ink,
    required this.line,
    required this.lineWidth,
    required this.glow,
    required this.glowOpacity,
    required this.primary,
    required this.onPrimary,
    required this.outline,
    required this.secondary,
  });

  factory RallyNoticePalette.of(BuildContext context) {
    if (Theme.of(context).brightness == Brightness.light) {
      return const RallyNoticePalette(
        surface: Color.fromRGBO(250, 229, 190, .98),
        title: Color(0xFF7A4600),
        ink: Color(0xFF2A1D05),
        line: Color(0xFF9A5E00),
        lineWidth: 3,
        glow: Color(0xFFDE8C0A),
        glowOpacity: .75,
        primary: Color(0xFF9A5E00),
        onPrimary: Colors.white,
        outline: Color.fromRGBO(122, 70, 0, .45),
        secondary: Color.fromRGBO(255, 255, 255, .55),
      );
    }
    final warning = context.tokens.colors.warning;
    return RallyNoticePalette(
      surface: const Color.fromRGBO(14, 22, 28, .94),
      title: warning,
      ink: const Color(0xFFE7EEF2),
      line: warning.withValues(alpha: .75),
      lineWidth: 2,
      glow: warning,
      glowOpacity: .55,
      primary: warning,
      onPrimary: const Color(0xFF1B1406),
      outline: const Color.fromRGBO(127, 140, 150, .45),
      secondary: const Color.fromRGBO(127, 140, 150, .10),
    );
  }

  final Color surface, title, ink, line, glow, primary, onPrimary;
  final Color outline, secondary;
  final double lineWidth, glowOpacity;
}
