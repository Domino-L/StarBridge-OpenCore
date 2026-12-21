import 'package:flutter/material.dart';

import '../styles/holiday_newyear_palette.dart';
import '../tokens/color_tokens.dart';
import 'holiday_theme.dart';
import 'surface_print.dart';
import 'shell_frame_backdrop.dart';

/// 元旦（D654 选定"红金·灯笼"）。生效 01-01 到 01-03，按本机本地日期；
/// 圣诞到 12-31 止，次日零点直接换成元旦。
/// 印花是红灯笼、金色小烟花、金星和金点。
final HolidayTheme newyearHolidayTheme = HolidayTheme(
  id: 'newyear',
  day: HolidayDate(1, 1),
  frameBackdrop: const ShellFrameBackdrop(
    dark: AssetImage('assets/brand/holiday/newyear_chrome_dark.png'),
    light: AssetImage('assets/brand/holiday/newyear_chrome_light.png'),
    randomFireworks: true,
  ),
  start: HolidayDate(1, 1),
  end: HolidayDate(1, 3),
  iconVariant: 'newyear',
  blessingKey: 'home.holiday.newyear',
  mark: const HolidayMarkArt(
    darkSurface: 'assets/brand/holiday/newyear_mark_dark_surface.png',
    lightSurface: 'assets/brand/holiday/newyear_mark_light_surface.png',
  ),
  dark: HolidayPalette(
    accent: HolidayNewYearPalette.accentDark,
    accentSoft: HolidayNewYearPalette.accentSoftDark,
    onAccent: HolidayNewYearPalette.onAccentDark,
    focusRing: HolidayNewYearPalette.focusRingDark,
    navigation: HolidayNewYearPalette.navigationDark,
    chrome: HolidayNewYearPalette.chromeDark,
    ground: HolidayNewYearPalette.groundDark,
    line: HolidayNewYearPalette.lineDark,
    selected: HolidayNewYearPalette.selectedDark,
  ),
  light: HolidayPalette(
    accent: HolidayNewYearPalette.accentLight,
    accentSoft: HolidayNewYearPalette.accentSoftLight,
    onAccent: HolidayNewYearPalette.onAccentLight,
    focusRing: HolidayNewYearPalette.focusRingLight,
    navigation: HolidayNewYearPalette.navigationLight,
    chrome: HolidayNewYearPalette.chromeLight,
    ground: HolidayNewYearPalette.groundLight,
    line: HolidayNewYearPalette.lineLight,
    selected: HolidayNewYearPalette.selectedLight,
  ),
  printDark: _newyearPrintDark,
  printLight: _newyearPrintLight,
);

// 一块 240×210 的印花：两盏灯笼是红，烟花、星和点是金。
const _newyearOpacityDark = {
  SurfaceRole.navigation: .30,
  SurfaceRole.chrome: .16,
  SurfaceRole.ground: .18,
};
const _newyearOpacityLight = {
  SurfaceRole.navigation: .22,
  SurfaceRole.chrome: .12,
  SurfaceRole.ground: .14,
};

final _newyearPrintDark = SurfacePrintSpec(
  tileWidth: 240,
  tileHeight: 210,
  opacity: _newyearOpacityDark,
  stamps: _newyearStamps(
    red: HolidayNewYearPalette.printRedDark,
    gold: HolidayNewYearPalette.printGoldDark,
  ),
);

final _newyearPrintLight = SurfacePrintSpec(
  tileWidth: 240,
  tileHeight: 210,
  opacity: _newyearOpacityLight,
  stamps: _newyearStamps(
    red: HolidayNewYearPalette.printRedLight,
    gold: HolidayNewYearPalette.printGoldLight,
  ),
);

// 顺序就是绘制顺序。位置和选定预览（release-074/newyear-preview）一致。
List<PrintStamp> _newyearStamps({required Color red, required Color gold}) => [
  PrintStamp(PrintMotif.lantern, dx: 42, dy: 52, size: 1.5, color: red),
  PrintStamp(PrintMotif.lantern, dx: 180, dy: 150, size: 1.1, color: red),
  PrintStamp(PrintMotif.firework, dx: 130, dy: 60, size: 10, color: gold),
  PrintStamp(PrintMotif.star, dx: 96, dy: 150, size: 5.5, color: gold),
  PrintStamp(PrintMotif.star, dx: 214, dy: 52, size: 4.5, color: gold),
  PrintStamp(PrintMotif.dot, dx: 120, dy: 20, size: 1.4, color: gold),
  PrintStamp(PrintMotif.dot, dx: 64, dy: 196, size: 1.3, color: gold),
  PrintStamp(PrintMotif.dot, dx: 226, dy: 110, size: 1.4, color: gold),
];
