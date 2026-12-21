import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/home_strings.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_spring_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_backdrop.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_fireworks.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_spring.dart';

void main() {
  final calendar = BuiltInHolidayCalendar();

  test('除夕起 8 天，每年按农历表走', () {
    for (final entry in springHolidayStarts.entries) {
      final first = entry.value.at(entry.key);
      final last = DateTime(first.year, first.month, first.day + 7, 23, 59);
      final after = DateTime(first.year, first.month, first.day + 8);
      expect(calendar.activeOn(first), springHolidayTheme, reason: '$first');
      expect(calendar.activeOn(last), springHolidayTheme, reason: '$last');
      expect(
        calendar.activeOn(first.subtract(const Duration(minutes: 1))),
        isNull,
      );
      expect(calendar.activeOn(after), isNull, reason: '$after');
      expect(calendar.nextChangeAfter(first), after);
    }
    expect(calendar.nextChangeAfter(DateTime(2027, 1, 4)), DateTime(2027, 2, 5));
    expect(calendar.activeOn(DateTime(2027, 2, 12)), springHolidayTheme);
    // 2028 年照 2028 的日子，不沿用 2027 的。
    expect(calendar.activeOn(DateTime(2028, 2, 8)), isNull);
    // 表外的年份没有春节。
    expect(calendar.activeOn(DateTime(2037, 2, 14)), isNull);
  });

  testWidgets('展开和收起各画一次，尺寸不变不重画', (tester) async {
    final cache = ShellFrameFireworksCache();
    addTearDown(cache.dispose);
    Future<void> pump(bool collapsed) => tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          child: CustomPaint(
            size: const Size(600, 700),
            painter: ShellFrameSpringPainter(
              dark: true,
              collapsed: collapsed,
              cache: cache,
            ),
          ),
        ),
      ),
    );
    await pump(false);
    expect(cache.builds, 1);
    await pump(false);
    expect(cache.builds, 1);
    await pump(true);
    expect(cache.builds, 2);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  for (final dark in [true, false]) {
    for (final collapsed in [false, true]) {
      testWidgets('收起的版式不超出图标栏，展开的不超出侧栏：'
          '${dark ? '深' : '浅'}色，${collapsed ? '收起' : '展开'}', (tester) async {
        final cache = ShellFrameFireworksCache();
        addTearDown(cache.dispose);
        final key = GlobalKey();
        await tester.pumpWidget(
          Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: CustomPaint(
                size: const Size(800, 600),
                painter: ShellFrameSpringPainter(
                  dark: dark,
                  collapsed: collapsed,
                  cache: cache,
                ),
              ),
            ),
          ),
        );
        final image = (await tester.runAsync(
          () => (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(),
        ))!;
        final bytes = (await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        ))!;
        // 顶栏以下、超过侧栏宽度的地方是内容区，这里画了也看不见，
        // 等于露半个。
        final edge = collapsed ? 72 : 250;
        var strongest = 0;
        for (var y = 72; y < image.height; y++) {
          for (var x = edge; x < image.width; x++) {
            final a = bytes.getUint8((y * image.width + x) * 4 + 3);
            if (a > strongest) strongest = a;
          }
        }
        image.dispose();
        expect(strongest, lessThan(24));
      });
    }
  }

  for (final dark in [true, false]) {
    testWidgets('侧栏文字在灯笼和梅枝上仍看得清：${dark ? '深' : '浅'}色', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.reset);
      final theme = springHolidayTheme;
      final palette = dark ? theme.dark : theme.light;
      final text = dark ? const Color(0xFF93A4AE) : const Color(0xFF4A5B64);
      final key = GlobalKey();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 1),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: palette.navigation,
                child: ShellFrameBackdropLayer(
                  backdrop: theme.frameBackdrop!,
                  dark: dark,
                  topBarHeight: 64,
                  navigationWidth: 224,
                ),
              ),
            ),
          ),
        ),
      );
      final context = key.currentContext!;
      await tester.runAsync(() async {
        await precacheImage(
          dark ? theme.frameBackdrop!.dark! : theme.frameBackdrop!.light!,
          context,
        );
      });
      await tester.pumpAndSettle();
      final image = (await tester.runAsync(
        () => (context.findRenderObject()! as RenderRepaintBoundary).toImage(),
      ))!;
      final bytes = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      double contrast(Color a, Color b) {
        final x = a.computeLuminance(), y = b.computeLuminance();
        return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
      }

      // 720 高时侧栏每一行的中线和中文标签的右端（主舰队、行动、房间、交易
      // 大厅、社区组织、浮层、工具、设置、收起侧栏）。
      for (final (row, right) in const [
        (96, 94),
        (146, 80),
        (196, 80),
        (246, 108),
        (296, 108),
        (548, 80),
        (598, 80),
        (648, 80),
        (698, 114),
      ]) {
        final ratios = <double>[];
        for (var y = row - 8; y <= row + 8; y++) {
          for (var x = 50; x <= right; x++) {
            final i = (y * image.width + x) * 4;
            ratios.add(
              contrast(
                text,
                Color.fromARGB(
                  255,
                  bytes.getUint8(i),
                  bytes.getUint8(i + 1),
                  bytes.getUint8(i + 2),
                ),
              ),
            );
          }
        }
        ratios.sort();
        // 去掉最差的 5%（花瓣、纸屑这样的小点），其余要到正文标准 4.5。
        final worst = ratios[ratios.length ~/ 20];
        debugPrint('row $row ${dark ? 'dark' : 'light'} ${worst.toStringAsFixed(2)}');
        expect(worst, greaterThanOrEqualTo(4.5), reason: 'row $row');
      }
      image.dispose();
    });
  }

  test('问候语带生肖，三种语言十二个都有', () {
    for (final table in [homeZhCn, homeZhTw, homeEn]) {
      expect(table['home.holiday.spring'], contains('{zodiac}'));
      for (var i = 0; i < 12; i++) {
        expect(table['home.zodiac.$i'], isNotEmpty);
      }
    }
    // 2027 年是羊年。
    expect(homeZhCn['home.zodiac.${(2027 - 2020) % 12}'], '羊');
    expect(homeEn['home.zodiac.${(2027 - 2020) % 12}'], 'Goat');
  });
}
