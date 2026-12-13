import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_alert_dialog.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_poll_compose_pickers.dart';
import 'package:starbridge_flutter/shared/time_picker_dialog.dart';

import '../_support/official_fleet_motion_helpers.dart' as test_app;
import 'clock_field_test.dart' show pickClock, clockShown;

void main() {
  for (final (locale, title, back, ok) in [
    (const Locale('zh', 'CN'), '选择时间', '返回', '确定'),
    (const Locale('zh', 'TW'), '選擇時間', '返回', '確定'),
    (const Locale('en'), 'Select a time', 'Back', 'Confirm'),
  ]) {
    testWidgets('poll shares dialog, keys and localized copy: $locale', (
      tester,
    ) async {
      final results = <TimeOfDay?>[];
      await tester.pumpWidget(
        test_app.app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                await pollPickTime(
                  context,
                  initial: const TimeOfDay(hour: 20, minute: 7),
                ),
              ),
              child: const Text('open'),
            ),
          ),
          suite: InteractionSuite.standard,
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(StarBridgeAlertDialog), findsOneWidget);
      expect(find.byKey(const Key('poll-time-dialog')), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      expect(find.text(ok), findsOneWidget);
      expect(clockShown(tester, 'poll-time'), '20:07');
      await pickClock(tester, 'poll-time', 'minute', 30);
      await tester.tap(find.text(back));
      await tester.pumpAndSettle();
      expect(results, [null]);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('poll-time-confirm')));
      await tester.pumpAndSettle();
      expect(results.last, const TimeOfDay(hour: 20, minute: 7));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await pickClock(tester, 'poll-time', 'hour', 21);
      await pickClock(tester, 'poll-time', 'minute', 45);
      await tester.tap(find.byKey(const Key('poll-time-confirm')));
      await tester.pumpAndSettle();
      expect(results.last, const TimeOfDay(hour: 21, minute: 45));
    });
  }

  testWidgets('caller title and barrier cancellation', (tester) async {
    final results = <TimeOfDay?>[];
    await tester.pumpWidget(
      test_app.app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await showStarBridgeTimePicker(
                context,
                initial: const TimeOfDay(hour: 8, minute: 22),
                titleBuilder: (_) => 'End time',
              ),
            ),
            child: const Text('open'),
          ),
        ),
        suite: InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('End time'), findsOneWidget);
    expect(clockShown(tester, 'time-picker'), '08:22');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(results, [null]);
  });
}
