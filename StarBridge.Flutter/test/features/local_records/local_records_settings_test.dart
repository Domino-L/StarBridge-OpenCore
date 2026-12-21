import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/local_records_entry.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_controller.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_panel.dart';
import 'package:starbridge_flutter/features/local_records/local_records_settings.dart';

import '../gameplay_time/gameplay_time_test.dart' as gameplay;
import 'local_records_test_support.dart';

void main() {
  for (final enabled in [true, false]) {
    testWidgets('Local detailed records can confirm $enabled while paused', (
      tester,
    ) async {
      final port = FakeRecordsPort()
        ..enabled = false
        ..confirmationRequired = true;
      addTearDown(port.changes.close);
      await tester.pumpWidget(
        recordsApp(
          LocalRecordsSettingsControl(port: port, gameplayEnabled: true),
        ),
      );
      await tester.pumpAndSettle();
      final paused = find.text('本机详细记录已暂停。请重新确认是否开启。');
      expect(paused, findsOneWidget);
      await tester.tap(
        find.byKey(
          Key(enabled ? 'local-records-switch' : 'local-records-confirm-off'),
        ),
      );
      await tester.pumpAndSettle();
      expect(port.writes, [enabled]);
      expect(paused, findsNothing);
    });
  }

  testWidgets(
    'detailed records switch uses its own bridge and tracks legacy consent',
    (tester) async {
      final gameplayHarness = gameplay.Harness();
      final port = FakeRecordsPort();
      addTearDown(port.changes.close);
      await tester.pump();
      gameplayHarness.controller.value = const GameplayTimeView(
        consent: 'declined',
      );
      String? route;
      await tester.pumpWidget(
        gameplay.app(
          Actions(
            actions: {
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) => route = intent.route,
              ),
            },
            child: LocalRecordsEntryScope(
              available: true,
              child: GameplayTimePanel(
                controller: gameplayHarness.controller,
                localRecordsBuilder: (gameplayEnabled) =>
                    LocalRecordsSettingsControl(
                      port: port,
                      gameplayEnabled: gameplayEnabled,
                    ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const switchKey = Key('local-records-switch');
      final control = find.byKey(switchKey);
      final warning = find.text('游戏时长记录已关闭，按天的游玩时长不会记录');
      StarBridgeSwitch recordsSwitch() => tester.widget(
        find
            .ancestor(of: control, matching: find.byType(StarBridgeSwitch))
            .first,
      );
      expect(warning, findsOneWidget);
      expect(recordsSwitch().value, true);
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(port.writes, [false]);
      expect(recordsSwitch().value, false);
      expect(gameplayHarness.controller.value.consent, 'declined');
      gameplayHarness.controller.value = const GameplayTimeView(
        consent: 'allowed',
      );
      await tester.pumpAndSettle();
      expect(warning, findsNothing);

      final entry = find.byKey(const Key('open-local-records'));
      expect(find.text('查看我的记录'), findsOneWidget);
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(route, localRecordsRoute);
      expect(route, '/profile/local-records');
      await tester.pumpWidget(const SizedBox());
      await gameplayHarness.close(tester);
    },
  );
}
