import 'package:flutter/material.dart';

/// 春节外观（D877）用到的颜色：红底金字，灯笼、梅花和鞭炮。
/// 通知小标和状态色不动。
abstract final class HolidaySpringPalette {
  static const accentDark = Color(0xFFE9B552);
  static const accentSoftDark = Color(0xFF3D2410);
  static const onAccentDark = Color(0xFF2A1503);
  static const focusRingDark = Color(0xFFF3CC7C);

  static const accentLight = Color(0xFFB3241F);
  static const accentSoftLight = Color(0xFFFBE0D8);
  static const onAccentLight = Color(0xFFFFFFFF);
  static const focusRingLight = Color(0xFFC53A2E);

  static const navigationDark = Color(0xFF1D0B0B);
  static const chromeDark = Color(0xFF260E0E);
  static const groundDark = Color(0xFF110506);
  static const lineDark = Color(0xFF4C2A1D);
  static const selectedDark = Color(0xFF47180F);

  static const navigationLight = Color(0xFFFDF1EB);
  static const chromeLight = Color(0xFFFFF8F3);
  static const groundLight = Color(0xFFF6E4DB);
  static const lineLight = Color(0xFFE2C2B0);
  static const selectedLight = Color(0xFFF9DCD1);
}

/// 外框上的灯笼、梅枝和鞭炮。深浅两套只有枝干、花瓣和光晕浓淡不同。
abstract final class HolidaySpringArt {
  static const lanternGlow = Color(0xFFFF7A3C);
  static const lanternBody = [
    Color(0xFFFFC266),
    Color(0xFFEA5A2E),
    Color(0xFFC22A24),
    Color(0xFF8E1A1C),
  ];
  static const lanternRib = Color(0xFF7A1216);
  static const lanternSheen = Color(0xFFFFE2B0);
  static const lanternShade = Color(0xFF4A070B);
  static const tasselShade = Color(0xFF8E1F20);
  static const petalRim = Color(0xFFFFD6DA);
  static const calyx = Color(0xFF6E2A22);
  static const barkLit = Color(0x66E8C3A8);
  static const barkShade = Color(0x8C2E1C17);
  static const crackerSheen = Color(0xFFFF7A55);
  static const crackerMouth = Color(0xFF5A0D10);
  static const goldDeep = Color(0xFF7A5016);
  static const goldEdge = Color(0xFF9A6A20);
  static const goldShine = Color(0xFFF2CE78);
  static const gold = Color(0xFFE8B84A);
  static const cord = Color(0xFFD9A84A);
  static const tasselRed = Color(0xFFC8302C);

  static const petalEdgeDark = Color(0xFFC8344A);
  static const petalEdgeLight = Color(0xFFC23048);
  static const petalHeartDark = Color(0xFFF3A9AE);
  static const petalHeartLight = Color(0xFFF0A0A6);
  static const bud = Color(0xFFC23048);
  static const fallenPetal = Color(0xFFD8566A);
  static const barkDark = Color(0xFF8A6656);
  static const barkLight = Color(0xFF5E3F34);

  static const crackerShade = Color(0xFF8E1A1C);
  static const crackerFace = Color(0xFFE4432F);
  static const sparkGlow = Color(0xFFFFC14D);
  static const sparkPale = Color(0xFFFFE6A8);
  static const spark = Color(0xFFF0A23A);
  static const paperRed = Color(0xFFD33A30);
}
