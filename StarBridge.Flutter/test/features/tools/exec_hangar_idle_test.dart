import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/tools/tools_card_data.dart';
import 'package:starbridge_flutter/features/tools/cached_exec_hangar.dart';
import 'package:starbridge_flutter/features/tools/mission_records_controller.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import '../../_support/idle_timer_probe.dart';
import '../friends/social_layout_test.dart' show size;
import 'exec_hangar_test.dart' show ExperiencePort, app, origin;

void main() {
  testWidgets('hangar clock stops in background and hidden subtrees', (
    t,
  ) async {
    size(t, const Size(1440, 1000));
    final probe = IdleTimerProbe();
    final port = ExperiencePort();
    var elapsed = Duration.zero;
    final cache = CachedExecHangar(
      port,
      elapsed: () => elapsed,
      wallNow: () => origin.add(elapsed),
    );
    final records = MissionRecordsController(null);
    await cache.read();
    await probe.run(() async {
      Future<void> show({bool visible = true}) => t.pumpWidget(
        app(
          TickerMode(
            enabled: visible,
            child: ToolsHangarCardData(hangar: cache, records: records),
          ),
          const Locale('en'),
          AppearanceMode.dark,
        ),
      );
      await show();
      await t.pumpAndSettle();
      const second = Duration(seconds: 1);
      expect(probe.active(second), 1);
      expect(find.text('01:05:00'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(probe.active(second), 0);
      final calls = probe.calls[second] ?? 0;
      elapsed = const Duration(seconds: 70);
      await t.pump(const Duration(seconds: 70));
      expect(probe.calls[second] ?? 0, calls);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      expect(probe.active(second), 1);
      expect(
        find.text('01:03:50'),
        findsOneWidget,
        reason:
            'Resume paints the current countdown without waiting one second.',
      );
      await show(visible: false);
      expect(probe.active(second), 0);
      await show();
      expect(probe.active(second), 1);
      await t.pumpWidget(const SizedBox());
      cache.dispose();
      records.dispose();
    });
  });
}
