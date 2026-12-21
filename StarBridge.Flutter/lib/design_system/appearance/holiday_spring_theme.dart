import 'package:flutter/material.dart';

import '../styles/holiday_spring_palette.dart';
import 'holiday_newyear_theme.dart';
import 'holiday_theme.dart';
import 'shell_frame_backdrop.dart';

/// 除夕对应的公历日期。农历换算不在客户端里做，按年查表；表里没有的年份
/// 不生效。原生日历（windows/runner/native_holiday_calendar.h）用同一张表。
const springHolidayStarts = <int, HolidayDate>{
  2027: HolidayDate(2, 5),
  2028: HolidayDate(1, 25),
  2029: HolidayDate(2, 12),
  2030: HolidayDate(2, 2),
  2031: HolidayDate(1, 22),
  2032: HolidayDate(2, 10),
  2033: HolidayDate(1, 30),
  2034: HolidayDate(2, 18),
  2035: HolidayDate(2, 7),
  2036: HolidayDate(1, 27),
};

/// 春节（D877）。除夕起 8 天，2027 年是 02-05 到 02-12。
/// 底图沿用元旦的远景光斑（去掉了左上角那半朵），灯笼、梅花和鞭炮由
/// ShellFrameSpringPainter 画；印花和元旦一样是灯笼与金色小烟花。
final HolidayTheme springHolidayTheme = HolidayTheme(
  id: 'spring',
  frameBackdrop: const ShellFrameBackdrop(
    dark: AssetImage('assets/brand/holiday/spring_chrome_dark.png'),
    light: AssetImage('assets/brand/holiday/spring_chrome_light.png'),
    springFestival: true,
  ),
  start: const HolidayDate(2, 5),
  end: const HolidayDate(2, 12),
  startByYear: springHolidayStarts,
  // 首页倒计时数到正月初一：除夕后一天。
  dayAfterStart: 1,
  iconVariant: 'spring',
  blessingKey: 'home.holiday.spring',
  mark: const HolidayMarkArt(
    darkSurface: 'assets/brand/holiday/spring_mark_dark_surface.png',
    lightSurface: 'assets/brand/holiday/spring_mark_light_surface.png',
  ),
  dark: const HolidayPalette(
    accent: HolidaySpringPalette.accentDark,
    accentSoft: HolidaySpringPalette.accentSoftDark,
    onAccent: HolidaySpringPalette.onAccentDark,
    focusRing: HolidaySpringPalette.focusRingDark,
    navigation: HolidaySpringPalette.navigationDark,
    chrome: HolidaySpringPalette.chromeDark,
    ground: HolidaySpringPalette.groundDark,
    line: HolidaySpringPalette.lineDark,
    selected: HolidaySpringPalette.selectedDark,
  ),
  light: const HolidayPalette(
    accent: HolidaySpringPalette.accentLight,
    accentSoft: HolidaySpringPalette.accentSoftLight,
    onAccent: HolidaySpringPalette.onAccentLight,
    focusRing: HolidaySpringPalette.focusRingLight,
    navigation: HolidaySpringPalette.navigationLight,
    chrome: HolidaySpringPalette.chromeLight,
    ground: HolidaySpringPalette.groundLight,
    line: HolidaySpringPalette.lineLight,
    selected: HolidaySpringPalette.selectedLight,
  ),
  printDark: newyearHolidayTheme.printDark,
  printLight: newyearHolidayTheme.printLight,
);
