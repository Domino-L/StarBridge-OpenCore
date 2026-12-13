import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/community_announcement_entry.dart';
import 'package:starbridge_flutter/features/communities/community_announcements_controller.dart';

import '../../app/menu_overlay/menu_read_timers.dart';
import '../../support/text_fit_assertions.dart';
import 'community_announcements_controller_test.dart' show AnnouncementsFake;
import 'community_announcements_test.dart' show target;

void main() {
  testWidgets(
    'hidden announcement entry has no poll; showing catches up once',
    (tester) async {
      final timers = MenuReadTimers();
      final port = AnnouncementsFake()..current = null;
      final model = CommunityAnnouncementsController(port, target);
      final visible = ValueNotifier(false);
      await runZoned(() async {
        try {
          await tester.pumpWidget(
            textFitApp(
              ValueListenableBuilder<bool>(
                valueListenable: visible,
                builder: (_, enabled, _) => TickerMode(
                  enabled: enabled,
                  child: CommunityAnnouncementEntry(
                    port: port,
                    targetRef: target,
                    controller: model,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          // The entry's existing one-time enter is separate from polling.
          final initialReads = port.reads.length;
          expect(
            timers.activeBetween(Duration.zero, const Duration(minutes: 2)),
            isEmpty,
          );
          await tester.pump(const Duration(seconds: 60));
          expect(port.reads, hasLength(initialReads));
          expect(
            timers.activeBetween(Duration.zero, const Duration(minutes: 2)),
            isEmpty,
          );

          visible.value = true;
          await tester.pump();
          await tester.pump();
          expect(port.reads, hasLength(initialReads + 1));
          var labelNotifications = 0;
          void labelsChanged() => labelNotifications++;
          model.addListener(labelsChanged);
          await tester.pump(const Duration(seconds: 2));
          expect(labelNotifications, 1);
          model.removeListener(labelsChanged);
          for (var tick = 0; tick < 3; tick++) {
            await tester.pump(const Duration(seconds: 2));
          }
          expect(port.reads, hasLength(initialReads + 1));
          await tester.pump(const Duration(seconds: 2));
          expect(port.reads, hasLength(initialReads + 2));

          // Hiding mid-cycle resets the five-tick counter.
          await tester.pump(const Duration(seconds: 4));
          visible.value = false;
          await tester.pump();
          final hiddenReads = port.reads.length;
          await tester.pump(const Duration(seconds: 60));
          expect(port.reads, hasLength(hiddenReads));
          expect(
            timers.activeBetween(Duration.zero, const Duration(minutes: 2)),
            isEmpty,
          );
          visible.value = true;
          await tester.pump();
          expect(port.reads, hasLength(hiddenReads + 1));
          for (var tick = 0; tick < 4; tick++) {
            await tester.pump(const Duration(seconds: 2));
          }
          expect(port.reads, hasLength(hiddenReads + 1));
          await tester.pump(const Duration(seconds: 2));
          expect(port.reads, hasLength(hiddenReads + 2));
        } finally {
          await tester.pumpWidget(const SizedBox());
          model.dispose();
          await port.changes.close();
          visible.dispose();
        }
      }, zoneSpecification: timers.zone);
    },
  );
}
