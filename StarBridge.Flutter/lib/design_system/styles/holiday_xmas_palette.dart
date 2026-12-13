import 'package:flutter/material.dart';

/// 圣诞特别外观（H3 定稿，2026-10-29）用到的颜色。
///
/// 规则：底色一种（略偏冷的星桥深色）、按钮一种（暖金）、通知小标不动；
/// 印花是细线稿，以雪银为主，金、红、绿只占少量，并且红不和金挨在一起。
abstract final class HolidayXmasPalette {
  // 主色：按钮、侧栏选中项、链接、开关开启态。
  static const accentDark = Color(0xFFE8B65A);
  static const accentSoftDark = Color(0xFF3A2E14);
  static const onAccentDark = Color(0xFF1F1604);
  static const focusRingDark = Color(0xFFF3D27A);

  static const accentLight = Color(0xFF9A6A10);
  static const accentSoftLight = Color(0xFFF6EBD0);
  static const onAccentLight = Color(0xFFFFFFFF);
  static const focusRingLight = Color(0xFFA77516);

  // 底色：只比平时略冷一点，布局和文字都不变。
  static const navigationDark = Color(0xFF0B131B);
  static const chromeDark = Color(0xFF0F1A24);
  static const groundDark = Color(0xFF070C12);
  static const lineDark = Color(0xFF22313D);
  static const selectedDark = Color(0xFF3A2E14);

  static const navigationLight = Color(0xFFF3F7FA);
  static const chromeLight = Color(0xFFF8FBFC);
  static const groundLight = Color(0xFFEAF0F4);
  static const lineLight = Color(0xFFC6D2D9);
  static const selectedLight = Color(0xFFF6EBD0);

  // 印花（深色底）：雪银为主，金、红、绿少量。
  static const printSilverDark = Color(0xFFDDE9F2);
  static const printGoldDark = Color(0xFFE8C66A);
  static const printRed = Color(0xFFE0453C);
  static const printGreenDark = Color(0xFF56C287);

  // 印花（浅色底）：同样的图案，用更深的墨色才看得见。
  static const printSilverLight = Color(0xFF5B7388);
  static const printGoldLight = Color(0xFFB08A2E);
  static const printGreenLight = Color(0xFF2E8E5F);
}

/// 圣诞外框背景（底色、光斑、雪花、灯串、松枝）的颜色。
abstract final class HolidayXmasBackdropPalette {
  static const baseDark = [Color(0xFF0E1B26), Color(0xFF08121A)];
  static const baseLight = [Color(0xFFF1F6F9), Color(0xFFE6EEF3)];
  static const bokehDark = [
    Color(0xFFE8B65A),
    Color(0xFFE0453C),
    Color(0xFF56C287),
  ];
  static const bokehLight = [
    Color(0xFFD9A25A),
    Color(0xFFD9786E),
    Color(0xFF7FB89A),
  ];
  static const flakeDark = Color(0xFFF2F7FF);
  static const flakeLight = Color(0xFF6F8FAA);
  static const farFlakeDark = Color(0xFFA8C4E6);
  static const farFlakeLight = Color(0xFF8CA5BC);
  static const lightsDark = [
    Color(0xFFFFC970),
    Color(0xFFFF6A57),
    Color(0xFFFFE9C4),
    Color(0xFF7FE0A8),
  ];
  static const lightsLight = [
    Color(0xFFE0A24E),
    Color(0xFFE0766A),
    Color(0xFFD9B98A),
    Color(0xFF6FB08D),
  ];
  static const wireDark = Color(0xFF2A3B33);
  static const wireLight = Color(0xFF8FA39A);
  static const pineDark = Color(0xFF24573D);
  static const pineLight = Color(0xFF7FA18E);
}
