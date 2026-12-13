import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/messages_unread.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/app/social_windows/window_message_groups.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_reply.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/group_unread_ledger.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'chat_window_sync_test.dart' show GroupHost;
import 'social_window_test.dart' show native, row;

void main() {
  setUpAll(loadFonts);
  for (final sameScope in [false, true]) {
    for (final state in ['signedOut', 'reauthorizationRequired']) {
      testWidgets(
        'R3 P1-1 $state reply probe waits for valid account snapshot; sameScope=$sameScope',
        (t) async {
          const channel = MethodChannel('starbridge/messages-surface');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          var valid = false, probes = 0;
          Map snapshot(int revision) => {
            'opening': 1,
            'revision': revision,
            'view': jsonEncode({
              'scope': valid && !sameScope
                  ? 'valid-account'
                  : 'blocked-account',
              'targetVersion': valid ? 2 : 1,
              'target': encodeConversation(row),
              'supportsSending': true,
              'replyCapable': true,
              'account': {'state': valid ? 'signedIn' : state},
            }),
          };
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'ready') return snapshot(1);
            if (call.method != 'rpc') return null;
            final args = call.arguments as Map;
            switch (args['op']) {
              case 'repliesAvailable':
                probes++;
                // A real RPC crosses an event boundary. Keep the pre-fix feedback
                // loop bounded by fake time so it fails the count, not a timeout.
                await Future<void>.delayed(const Duration(milliseconds: 10));
                if (!valid) {
                  throw PlatformException(code: 'messages.read.identity_lost');
                }
                return true;
              case 'directory':
                return [encodeConversation(row)];
              case 'history':
                return {
                  'ref': row.ref,
                  'messages': [
                    {
                      'sequence': 1,
                      'id': 'original',
                      'incoming': true,
                      'text': 'Original message',
                      'time': DateTime(2026).toIso8601String(),
                    },
                  ],
                  'oldest': 1,
                  'latest': 1,
                  'hasOlder': false,
                  'state': 'friend',
                  'canSend': true,
                };
            }
            return false;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
          for (var i = 0; i < 8; i++) {
            await t.pump(const Duration(milliseconds: 20));
          }
          // Unrelated snapshots must not restart the rejected probe either.
          await native(channel.name, 'snapshot', snapshot(2));
          for (var i = 0; i < 5; i++) {
            await t.pump(const Duration(milliseconds: 20));
          }
          final blockedProbes = probes;
          valid = true;
          await native(channel.name, 'snapshot', snapshot(3));
          await t.pump(const Duration(milliseconds: 20));
          await t.pumpAndSettle();
          final recoveredProbes = probes - blockedProbes;
          await t.tap(
            find.byType(DirectMessageBody),
            buttons: kSecondaryMouseButton,
          );
          await t.pumpAndSettle();
          expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(milliseconds: 20));
          expect(blockedProbes, 1);
          expect(recoveredProbes, 1);
          expect(t.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'R3 P1-2 late group receipt preserves newer unread and ignores stale receipt',
    (t) async {
      final host = GroupHost();
      host.session.acceptHostCapabilities([BridgeSocialSpaces.capability]);
      final ledger = GroupUnreadLedger.of(host.session);
      final badge = composeMessagesUnread(null, null, groups: ledger)!;
      const ref = (kind: SocialSpaceKind.group, key: 'g1');
      void record(int latest, int read) => ledger.record(
        ref,
        SocialSpaceHistory.fromJson({
          'generation': 1,
          'latestSequence': latest,
          'lastReadSequence': read,
          'messages': [],
        }),
      );
      final receipt = Completer<Object?>();
      final bridge = BridgeSocialSpaces(
        host.session,
        forward: (write, operation, fields) => receipt.future,
      );
      Map<String, Object?> mark(int through) => {
        'write': true,
        'operation': 'markRead',
        'fields': {'kind': 'GROUP', 'spaceKey': 'g1', 'through': through},
      };
      record(10, 0);
      expect(badge.value, 10);
      final pending = relayWindowGroup(bridge, mark(10));
      record(11, 0);
      receipt.complete(10);
      await pending;
      final lateUnread = badge.value;
      final staleBridge = BridgeSocialSpaces(
        host.session,
        forward: (_, _, _) async => 8,
      );
      await relayWindowGroup(staleBridge, mark(8));
      final staleUnread = badge.value;
      // A delayed passive history must not move the confirmed cursor backward.
      record(11, 0);
      final afterHistory = badge.value;
      await t.runAsync(host.close);
      expect(lateUnread, 1);
      expect(staleUnread, 1);
      expect(afterHistory, 1);
      expect(ledger.line(ref)?.unread, 1);
    },
  );
}
