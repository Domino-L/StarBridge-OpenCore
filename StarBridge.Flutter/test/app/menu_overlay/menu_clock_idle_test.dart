import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_clock.dart';
import 'package:starbridge_flutter/platform/window/menu_display_preferences.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import '../../_support/idle_timer_probe.dart';
import '../../features/tools/exec_hangar_test.dart' show app;

void main() {
  testWidgets('clock schedules only while time or date is displayed', (
    t,
  ) async {
    final probe = IdleTimerProbe();
    await probe.run(() async {
      Future<void> show(bool clock, bool date) => t.pumpWidget(
        app(
          MenuClock(
            preferences: MenuDisplayPreferences(
              showClock: clock,
              showDate: date,
              showPresence: false,
            ),
          ),
          const Locale('en'),
          AppearanceMode.dark,
        ),
      );
      await show(false, false);
      expect(probe.active(const Duration(seconds: 1)), 0);
      await show(true, false);
      expect(probe.active(const Duration(seconds: 1)), 1);
      expect(find.byKey(const ValueKey('menu-local-clock')), findsOneWidget);
      await show(false, true);
      expect(probe.active(const Duration(seconds: 1)), 1);
      expect(find.byKey(const ValueKey('menu-local-date')), findsOneWidget);
      await show(false, false);
      expect(probe.active(const Duration(seconds: 1)), 0);
      await t.pumpWidget(const SizedBox());
    });
  });
}
