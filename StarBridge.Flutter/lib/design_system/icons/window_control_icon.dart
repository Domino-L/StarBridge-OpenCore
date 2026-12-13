import 'package:flutter/material.dart';

import 'avionics_icon.dart';

enum WindowGlyph { minimize, maximize, restore, close, chat, openMain }

class WindowControlIcon extends StatelessWidget {
  const WindowControlIcon(this.glyph, {this.size = 15, this.color, super.key});
  final WindowGlyph glyph;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) =>
      AvionicsIcon('Window.${glyph.name}', size: size, color: color);
}
