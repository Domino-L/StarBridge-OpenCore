// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';

import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/appearance/holiday_appearance_controller.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../design_system/appearance/holiday_calendar_test.dart'
    show localWallTime;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final offsetHours in [8, -6, -10, 14]) {
    test('single alarm switches/rearms/cancels in UTC$offsetHours', () {
      FakeAsync().run((async) {
        final offset = Duration(hours: offsetHours);
        final origin = DateTime.utc(2026, 12, 31, 23, 59, 59).subtract(offset);
        final preferences = InMemoryAppPreferences();
        final chrome = InMemoryWindowChrome();
        final controller = HolidayAppearanceController(
          calendar: BuiltInHolidayCalendar(),
          preferences: preferences.projection,
          windowChrome: chrome,
          now: () => localWallTime(origin.add(async.elapsed), offset),
        );
        expect(controller.layers.value.holiday?.id, 'xmas');
        expect(controller.nextCheck, DateTime(2027, 1, 1));
        expect(async.pendingTimers.length, 1);
        expect(async.periodicTimerCount, 0);
        async.elapse(const Duration(milliseconds: 999));
        expect(controller.layers.value.holiday?.id, 'xmas');
        async.elapse(const Duration(milliseconds: 1));
        expect(controller.layers.value.holiday?.id, 'newyear');
        expect(controller.nextCheck, DateTime(2027, 1, 4));
        expect(async.pendingTimers.length, 1);
        expect(chrome.commands, contains('setIconVariant:newyear'));
        async.elapse(const Duration(days: 3));
        expect(controller.layers.value.holidayActive, isFalse);
        expect(controller.nextCheck, DateTime(2027, 10, 24));
        expect(async.pendingTimers.length, 1);
        expect(chrome.commands.last, 'setIconVariant:default');
        controller.dispose();
        expect(async.pendingTimers, isEmpty);
        preferences.dispose();
      });
    });
  }

  test('resume re-reads changed date and replaces the pending alarm', () {
    FakeAsync().run((async) {
      var now = DateTime(2026, 12, 10, 12);
      final preferences = InMemoryAppPreferences();
      final controller = HolidayAppearanceController(
        calendar: BuiltInHolidayCalendar(),
        preferences: preferences.projection,
        now: () => now,
      );
      now = DateTime(2027, 1, 1);
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      expect(controller.layers.value.holiday?.id, 'newyear');
      expect(controller.nextCheck, DateTime(2027, 1, 4));
      expect(async.pendingTimers.length, 1);
      // A zone/time change while hidden is corrected on focus, without ticks.
      now = DateTime(2026, 12, 31, 23, 59, 59);
      TestWidgetsFlutterBinding.instance.handleViewFocusChanged(
        const ViewFocusEvent(
          viewId: 0,
          state: ViewFocusState.focused,
          direction: ViewFocusDirection.undefined,
        ),
      );
      expect(controller.layers.value.holiday?.id, 'xmas');
      expect(controller.nextCheck, DateTime(2027, 1, 1));
      expect(async.pendingTimers.length, 1);
      controller.dispose();
      expect(async.pendingTimers, isEmpty);
      preferences.dispose();
    });
  });
}
