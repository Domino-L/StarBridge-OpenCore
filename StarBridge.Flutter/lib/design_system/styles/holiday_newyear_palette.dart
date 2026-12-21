import 'package:flutter/material.dart';

/// 元旦特别外观（D654 选定"红金·灯笼"）用到的颜色。
///
/// 规则和圣诞、万圣节一样：底色一种（偏暖深红黑）、按钮一种（暖红）、
/// 通知小标和状态色不动；印花是淡淡的线稿，红灯笼为主，金色点缀。
abstract final class HolidayNewYearPalette {
  // 主色：按钮、侧栏选中项、链接、开关开启态。
  static const accentDark = Color(0xFFE0553F);
  static const accentSoftDark = Color(0xFF3A1A14);
  static const onAccentDark = Color(0xFF1F0A06);
  static const focusRingDark = Color(0xFFF08A74);

  static const accentLight = Color(0xFFB63A27);
  static const accentSoftLight = Color(0xFFF8E2DC);
  static const onAccentLight = Color(0xFFFFFFFF);
  static const focusRingLight = Color(0xFFC4452F);

  // 底色：只比平时略暖，布局和文字都不变。
  static const navigationDark = Color(0xFF140C0D);
  static const chromeDark = Color(0xFF1A1011);
  static const groundDark = Color(0xFF0C0708);
  static const lineDark = Color(0xFF3A2224);
  static const selectedDark = Color(0xFF3A1A14);

  static const navigationLight = Color(0xFFFAF3F1);
  static const chromeLight = Color(0xFFFCF8F7);
  static const groundLight = Color(0xFFF3E8E5);
  static const lineLight = Color(0xFFDCC8C4);
  static const selectedLight = Color(0xFFF8E2DC);

  // 印花（深色底）：灯笼红、金；少量银点。
  static const printRedDark = Color(0xFFE0553F);
  static const printGoldDark = Color(0xFFE8C66A);

  // 印花（浅色底）：同样的图案，用更深的墨色才看得见。
  static const printRedLight = Color(0xFFB63A27);
  static const printGoldLight = Color(0xFFB08A2E);
}

/// 外框烟花层的颜色（深/浅各一套）：近一些的暖色，远处的偏冷。
abstract final class HolidayFireworksPalette {
  static const warmDark = [
    Color(0xFFFFB45A),
    Color(0xFFFF6A4C),
    Color(0xFFFFE6BC),
  ];
  static const warmLight = [
    Color(0xFFD9822B),
    Color(0xFFC8423A),
    Color(0xFFB8903C),
  ];
  static const coolDark = [Color(0xFF8EA6FF), Color(0xFFB99BF2)];
  static const coolLight = [Color(0xFF6C7FC4), Color(0xFF9A74B8)];
}
