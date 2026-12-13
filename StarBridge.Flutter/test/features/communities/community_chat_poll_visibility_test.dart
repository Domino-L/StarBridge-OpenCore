import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/community_author_projection_port.dart';
import 'package:starbridge_flutter/features/communities/community_chat_panel.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';
import 'package:starbridge_flutter/features/communities/community_chat_read_schedule.dart';

import '../../app/menu_overlay/menu_read_timers.dart';
import '../../support/text_fit_assertions.dart';
import 'community_chat_controller_test.dart' show FakeChat, page;

class _FleetPort implements CommunityChatPort, CommunityChatAuthorRenewalPort {
  _FleetPort(this.chat);
  final FakeChat chat;
  int renewals = 0;
  @override
  bool get chatAvailable => chat.chatAvailable;
  @override
  bool get chatReadReceiptsAvailable => chat.chatReadReceiptsAvailable;
  @override
  Stream<void> get invalidations => chat.invalidations;
  @override
  bool get chatAuthorRenewalAvailable => true;
  @override
  Future<CommunityChatPage> renewChatAuthors(
    String targetRef, {
    int after = 0,
    List<String> observeMessageRefs = const [],
  }) async {
    renewals++;
    return chat.next;
  }

  @override
  Future<CommunityChatPage> readChat(
    String targetRef, {
    int after = 0,
    int before = 0,
  }) => chat.readChat(targetRef, after: after, before: before);
  @override
  Future<CommunityChatReadReceipt> markChatRead(
    String targetRef,
    CommunityChatMessage message,
  ) => chat.markChatRead(targetRef, message);
  @override
  Future<Map<String, Object?>> readChatDetail(
    String targetRef,
    String messageRef,
    int offset,
    String? version,
  ) => chat.readChatDetail(targetRef, messageRef, offset, version);
}

void main() {
  for (final fleet in [false, true]) {
    testWidgets(
      '${fleet ? 'fleet schedule' : 'ordinary poll'} pauses hidden chat',
      (tester) async {
        final timers = MenuReadTimers();
        final chat = FakeChat()
          ..next = page([], latest: 0, unread: 0, older: false);
        final fleetPort = _FleetPort(chat);
        final CommunityChatPort port = fleet ? fleetPort : chat;
        final visible = ValueNotifier(false);
        await runZoned(() async {
          try {
            await tester.pumpWidget(
              textFitApp(
                ValueListenableBuilder<bool>(
                  valueListenable: visible,
                  builder: (_, enabled, _) => TickerMode(
                    enabled: enabled,
                    child: CommunityChatPanel(
                      port: port,
                      targetRef: 'a' * 32,
                      name: 'Visibility fixture',
                      onBack: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            // Initial enter remains a one-time read; no hidden poll follows.
            final initialReads = chat.reads.length;
            expect(
              timers.activeBetween(Duration.zero, const Duration(minutes: 2)),
              isEmpty,
            );
            await tester.pump(const Duration(seconds: 60));
            expect(chat.reads, hasLength(initialReads));
            expect(fleetPort.renewals, 0);
            expect(
              timers.activeBetween(Duration.zero, const Duration(minutes: 2)),
              isEmpty,
            );

            visible.value = true;
            await tester.pump();
            await tester.pump(Duration.zero);
            expect(chat.reads, hasLength(initialReads + 1));
            if (!fleet) {
              await tester.pump(const Duration(seconds: 2));
              expect(chat.reads, hasLength(initialReads + 1));
              await tester.pump(const Duration(seconds: 1));
              expect(chat.reads, hasLength(initialReads + 2));
              await tester.pump(const Duration(seconds: 3));
              expect(chat.reads, hasLength(initialReads + 3));
            }

            visible.value = false;
            await tester.pump();
            final hiddenReads = chat.reads.length;
            await tester.pump(const Duration(seconds: 60));
            expect(chat.reads, hasLength(hiddenReads));
            expect(fleetPort.renewals, 0);
            // Includes both schedule wakeups and the two-minute idle watcher.
            expect(
              timers.activeBetween(Duration.zero, const Duration(minutes: 2)),
              isEmpty,
            );
            visible.value = true;
            await tester.pump();
            await tester.pump(Duration.zero);
            expect(chat.reads, hasLength(hiddenReads + 1));
          } finally {
            await tester.pumpWidget(const SizedBox());
            await chat.changes.close();
            visible.dispose();
          }
        }, zoneSpecification: timers.zone);
      },
    );
  }

  testWidgets('paused schedule ignores pokes and an in-flight completion', (
    tester,
  ) async {
    final timers = MenuReadTimers();
    await runZoned(() async {
      final held = Completer<({bool renewal, bool ok})?>();
      var reads = 0;
      final schedule = CommunityChatReadSchedule(
        paused: true,
        canRead: () => true,
        pushHealthy: () => false,
        renewalAvailable: () => false,
        userActive: () => true,
        read: ({required renewal}) {
          reads++;
          return held.future;
        },
      );
      try {
        schedule.poke();
        await tester.pump(const Duration(seconds: 60));
        expect(reads, 0);
        expect(
          timers.activeBetween(Duration.zero, const Duration(minutes: 2)),
          isEmpty,
        );
        schedule.resume();
        await tester.pump(Duration.zero);
        expect(reads, 1);
        schedule.pause();
        held.complete((renewal: false, ok: true));
        await tester.pump();
        schedule.poke();
        await tester.pump(const Duration(seconds: 60));
        expect(reads, 1);
        expect(
          timers.activeBetween(Duration.zero, const Duration(minutes: 2)),
          isEmpty,
        );
      } finally {
        schedule.dispose();
      }
    }, zoneSpecification: timers.zone);
  });
}
