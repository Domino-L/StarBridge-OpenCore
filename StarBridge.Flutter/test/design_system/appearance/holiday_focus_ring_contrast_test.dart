import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_halloween_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_newyear_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_spring_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_theme.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

// 节日浅色外观（D69，11-23）：焦点框叠在四种浅色底上都要不低于 3:1。
double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  for (final (name, theme) in [
    ('万圣节', halloweenHolidayTheme),
    ('圣诞', xmasHolidayTheme),
    ('元旦', newyearHolidayTheme),
    ('春节', springHolidayTheme),
  ]) {
    for (final mode in AppearanceMode.values) {
      test('$name ${mode.name}：主色上的文字对比度不低于 4.5:1', () {
        final p = theme.paletteFor(mode);
        expect(_contrast(p.onAccent, p.accent), greaterThanOrEqualTo(4.5));
      });
    }
    test('$name浅色焦点框对高亮底、页面底、导航底、卡片底都不低于 3:1', () {
      final p = theme.light;
      for (final (surface, color) in [
        ('selected', p.selected),
        ('ground', p.ground),
        ('navigation', p.navigation),
        ('chrome', p.chrome),
      ]) {
        expect(
          _contrast(p.focusRing, color),
          greaterThanOrEqualTo(3.0),
          reason: '$name focusRing on $surface',
        );
      }
    });
  }
}
