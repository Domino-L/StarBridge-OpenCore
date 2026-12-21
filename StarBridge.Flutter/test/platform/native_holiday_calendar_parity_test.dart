import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_spring_theme.dart';

void main() {
  test('native holiday table matches every built-in Dart theme', () {
    final source = File('windows/runner/native_holiday_calendar.h')
        .readAsStringSync();
    final table = source.split('kHolidays[] = {')[1].split('};')[0];
    final entries = RegExp(
      r'\{"([a-z]+)",\s*(\d+),\s*(\d+),\s*(\d+),\s*(\d+),\s*SmallIconVariant::(k\w+),\s*L"([^"]+)"(?:,\s*(true))?\}',
    ).allMatches(table).toList();
    final themes = BuiltInHolidayCalendar().themes;
    expect(entries.length, themes.length);
    expect(entries.map((e) => e[1]).toSet().length, entries.length);
    for (final theme in themes) {
      final entry = entries.singleWhere((e) => e[1] == theme.id);
      expect(int.parse(entry[2]!), theme.start.month);
      expect(int.parse(entry[3]!), theme.start.day);
      expect(int.parse(entry[4]!), theme.end.month);
      expect(int.parse(entry[5]!), theme.end.day);
      final variant = entry[6]!.substring(1).toLowerCase();
      expect(variant, theme.iconVariant);
      expect(entry[7], theme.mark.darkSurface.split('/').last);
      expect(entry[8] != null, theme.startByYear != null, reason: theme.id);
    }
    final lunar = source.split('kSpringStarts[] = {')[1].split('};')[0];
    final nativeStarts = {
      for (final m in RegExp(r'\{(\d{4}),\s*(\d+),\s*(\d+)\}').allMatches(lunar))
        int.parse(m[1]!): '${int.parse(m[2]!)}-${int.parse(m[3]!)}',
    };
    expect(nativeStarts, {
      for (final e in springHolidayStarts.entries) e.key: '${e.value}',
    });
    final preview = RegExp(r'kPreviewEnvironment\[\] = L"([^"]+)"')
        .firstMatch(source)![1]!;
    final runtime = File('lib/app/runtime/starbridge_runtime_host.dart')
        .readAsStringSync();
    final dartPreview = RegExp(r"environment\['(STARBRIDGE_HOLIDAY_PREVIEW)'\]")
        .firstMatch(runtime)![1];
    expect(preview, dartPreview);
  });
}
