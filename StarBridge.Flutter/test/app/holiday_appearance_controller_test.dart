import 'holiday_test_timer.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/appearance/holiday_appearance_controller.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/design_system/appearance/appearance_layers.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_halloween_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_newyear_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_theme.dart';
import 'package:starbridge_flutter/design_system/appearance/user_background.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

// 到了日期自动换上，过了日期自动改回；开关关掉就一直是平时；图标跟着换。
final class _Rig {
  _Rig(DateTime start, {bool enabled = true})
    : now = start,
      preferences = InMemoryAppPreferences(
        initial: AppPreferences.defaults.copyWith(holidayAppearance: enabled),
      ) {
    controller = HolidayAppearanceController(
      calendar: BuiltInHolidayCalendar(),
      preferences: preferences.projection,
      windowChrome: chrome,
      now: () => now,
      schedule: (delay, wake) {
        scheduled.add(delay);
        pendingWake = wake;
        return HolidayTestTimer(wake);
      },
    );
  }
  DateTime now;
  final InMemoryAppPreferences preferences;
  final chrome = InMemoryWindowChrome();
  late final HolidayAppearanceController controller;
  final scheduled = <Duration>[];
  void Function()? pendingWake;

  /// 时间走到 [to]，然后定时器醒来。
  void advanceTo(DateTime to) {
    now = to;
    pendingWake?.call();
  }

  AppearanceLayers get layers => controller.layers.value;
  List<String> get icons =>
      chrome.commands.where((c) => c.startsWith('setIconVariant:')).toList();
  void dispose() {
    controller.dispose();
    preferences.dispose();
    // Light/dark resource selection belongs to native code. Check the full
    // command log, so an unexpected theme command cannot hide in the filter.
    expect(
      chrome.commands,
      everyElement(
        isIn(const [
          'setIconVariant:default',
          'setIconVariant:xmas',
          'setIconVariant:halloween',
          'setIconVariant:newyear',
        ]),
      ),
      reason: '控制器只发送通用 variant 名称，浅色/深色资源由原生选择',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('节前是平时，到本地时间 12-11 零点自动换上，到 01-01 零点换元旦，01-04 零点改回', () async {
    final rig = _Rig(DateTime(2026, 12, 10, 9));
    addTearDown(rig.dispose);
    expect(rig.layers.holidayActive, isFalse);
    expect(rig.icons, isEmpty, reason: '启动就是默认图标，不用再发');
    expect(rig.controller.nextCheck, DateTime(2026, 12, 11, 0));
    // 零点准确触发。
    expect(rig.scheduled.single, DateTime(2026, 12, 11, 0).difference(rig.now));

    rig.advanceTo(DateTime(2026, 12, 11, 0, 0, 1));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holidayActive, isTrue);
    expect(rig.layers.holiday, xmasHolidayTheme);
    expect(rig.icons.last, 'setIconVariant:xmas');
    expect(rig.controller.nextCheck, DateTime(2027, 1, 1, 0));
    expect(rig.scheduled.last, DateTime(2027, 1, 1, 0).difference(rig.now));

    rig.advanceTo(DateTime(2027, 1, 1, 0, 0, 1));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holidayActive, isTrue);
    expect(rig.layers.holiday, newyearHolidayTheme);
    expect(rig.icons.last, 'setIconVariant:newyear');
    expect(rig.controller.nextCheck, DateTime(2027, 1, 4, 0));
    rig.advanceTo(DateTime(2027, 1, 2, 12));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holiday, newyearHolidayTheme);
    expect(rig.layers.holidayActive, isTrue);
    rig.advanceTo(DateTime(2027, 1, 4, 0, 0, 1));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holidayActive, isFalse);
    expect(rig.layers.holiday, isNull);
    expect(rig.controller.nextCheck, DateTime(2027, 2, 5));
    expect(rig.icons, [
      'setIconVariant:xmas',
      'setIconVariant:newyear',
      'setIconVariant:default',
    ]);
  });

  test('节日期间关掉开关：立刻改回平时；再打开：立刻换上', () async {
    final rig = _Rig(DateTime(2026, 12, 24, 20));
    addTearDown(rig.dispose);
    expect(rig.layers.holidayActive, isTrue);
    expect(rig.icons, ['setIconVariant:xmas']);

    await rig.preferences.setHolidayAppearance(false);
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holidayActive, isFalse);
    expect(rig.layers.holiday, xmasHolidayTheme, reason: '日历没变，只是关了');
    expect(rig.icons.last, 'setIconVariant:default');

    await rig.preferences.setHolidayAppearance(true);
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holidayActive, isTrue);
    expect(rig.icons, [
      'setIconVariant:xmas',
      'setIconVariant:default',
      'setIconVariant:xmas',
    ]);
  });

  test('跨年边界：12-31 最后一秒仍是圣诞，01-01 换元旦，01-04 恢复默认', () async {
    final rig = _Rig(DateTime(2026, 12, 31, 23, 59, 59));
    addTearDown(rig.dispose);
    expect(rig.layers.holiday, xmasHolidayTheme);
    expect(rig.icons, ['setIconVariant:xmas']);
    expect(rig.controller.nextCheck, DateTime(2027, 1, 1));

    rig.advanceTo(DateTime(2027, 1, 1));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holiday, newyearHolidayTheme);
    expect(rig.icons, ['setIconVariant:xmas', 'setIconVariant:newyear']);
    expect(rig.controller.nextCheck, DateTime(2027, 1, 4));

    rig.advanceTo(DateTime(2027, 1, 3, 23, 59, 59));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holiday, newyearHolidayTheme);
    expect(rig.icons, hasLength(2), reason: '同一节日不重复发送');

    rig.advanceTo(DateTime(2027, 1, 4));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holidayActive, isFalse);
    expect(rig.icons, [
      'setIconVariant:xmas',
      'setIconVariant:newyear',
      'setIconVariant:default',
    ]);
  });

  test('万圣节边界：10-24 零点开始，11-01 最后一秒仍生效，11-02 零点结束', () async {
    final rig = _Rig(DateTime(2026, 10, 23, 23, 59, 59));
    addTearDown(rig.dispose);
    expect(rig.layers.holidayActive, isFalse);
    expect(rig.icons, isEmpty);
    expect(rig.controller.nextCheck, DateTime(2026, 10, 24));

    rig.advanceTo(DateTime(2026, 10, 24));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holiday, halloweenHolidayTheme);
    expect(rig.icons, ['setIconVariant:halloween']);
    expect(rig.controller.nextCheck, DateTime(2026, 11, 2));

    rig.advanceTo(DateTime(2026, 11, 1, 23, 59, 59));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holidayActive, isTrue);
    expect(rig.icons, ['setIconVariant:halloween']);

    rig.advanceTo(DateTime(2026, 11, 2));
    await Future<void>.delayed(Duration.zero);
    expect(rig.layers.holidayActive, isFalse);
    expect(rig.icons, ['setIconVariant:halloween', 'setIconVariant:default']);
  });

  test('一开始就关着：节日期间也是平时，图标是默认', () {
    final rig = _Rig(DateTime(2026, 12, 25, 0), enabled: false);
    addTearDown(rig.dispose);
    expect(rig.layers.holidayActive, isFalse);
    expect(rig.icons, isEmpty);
  });

  test('用户背景图进来：节日照常，只是页面底色不印花', () {
    final rig = _Rig(DateTime(2026, 12, 25, 0));
    addTearDown(rig.dispose);
    rig.controller.setUserBackground(const UserBackgroundImage(path: 'a.jpg'));
    expect(rig.layers.userBackground, isNotNull);
    expect(rig.layers.holidayActive, isTrue);
    rig.controller.setUserBackground(null);
    expect(rig.layers.userBackground, isNull);
  });

  test('睡眠唤醒后 wake 会重新判断', () {
    final rig = _Rig(DateTime(2026, 12, 10, 0));
    addTearDown(rig.dispose);
    rig.now = DateTime(2026, 12, 20, 0);
    rig.controller.wake();
    expect(rig.layers.holidayActive, isTrue);
  });

  test('销毁后不再响应', () async {
    final rig = _Rig(DateTime(2026, 12, 10, 0));
    rig.controller.dispose();
    rig.advanceTo(DateTime(2026, 12, 20, 0));
    await rig.preferences.setHolidayAppearance(false);
    expect(rig.icons, isEmpty);
    rig.preferences.dispose();
  });
}
