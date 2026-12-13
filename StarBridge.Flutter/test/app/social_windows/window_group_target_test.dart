import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/shell/shell_messages_navigation.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_contract.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/social_spaces/message_groups.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import 'social_window_test.dart' as social;
import '../../features/friends/social_layout_test.dart' show loadFonts;

void main() {
  setUpAll(loadFonts);
  testWidgets(
    'reminder lookup rechecks sign-in before showing the window',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      const channel = MethodChannel('starbridge/messages-primary');
      var shown = 0, signedIn = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'show') shown++;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final port = social.Port()..pending = Completer<List<Conversation>>();
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: port,
        inbox: inbox,
        navigate: (_) async {},
      );
      final navigation = ShellMessagesNavigation(
        onOpeningFailed: () {},
        mounted: () => true,
        window: () => binding,
        openInbox: () async => false,
        available: () => signedIn,
      );
      final opening = navigation.openReminder(social.row.ref);
      signedIn = false;
      port.pending!.complete([social.row]);
      expect(await opening, isFalse);
      expect(shown, 0);
      binding.dispose();
      inbox.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'trade section filters the window even without group capability',
    (tester) async {
      const surface = MethodChannel('starbridge/messages-surface');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(surface, (call) async {
        if (call.method == 'ready') {
          return {
            'opening': 1,
            'revision': 1,
            'view': jsonEncode({
              'scope': 'trade-fixture',
              'targetVersion': 1,
              'section': 'trade',
              'coreEnabled': true,
            }),
          };
        }
        if (call.method == 'rpc' &&
            (call.arguments as Map)['op'] == 'directory') {
          return [
            encodeConversation(
              Conversation(
                'friend',
                'Friend fixture',
                '',
                DateTime(2026),
                0,
                'friend',
              ),
            ),
            encodeConversation(
              Conversation(
                'trade',
                'Trade fixture',
                '',
                DateTime(2026),
                0,
                'trade',
              ),
            ),
          ];
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(surface, null));
      await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await tester.pumpAndSettle();
      expect(find.text('Trade fixture'), findsWidgets);
      expect(find.text('Friend fixture'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final fromTrade in [false, true]) {
    testWidgets(
      'window retains the reminder group until its directory is ready; fromTrade=$fromTrade',
      (tester) async {
        final directory = Completer<Object?>();
        final operations = <String>[];
        const surface = MethodChannel('starbridge/messages-surface');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(surface, (call) async {
          if (call.method == 'ready') {
            return {
              'opening': 1,
              'revision': 1,
              'view': jsonEncode({
                'scope': 'group-fixture',
                'targetVersion': 1,
                'groups': true,
                'groupGeneration': 1,
                if (!fromTrade) 'groupTarget': 'g1',
                if (fromTrade) 'section': 'trade',
                if (fromTrade) 'tradeChat': true,
              }),
            };
          }
          if (call.method != 'rpc') return true;
          final args = call.arguments as Map;
          if (args['op'] == 'directory') return [];
          if (args['op'] == 'trade') return {'rows': [], 'count': 0};
          if (args['op'] != 'groups') return true;
          final operation = args['operation'] as String;
          operations.add(operation);
          return switch (operation) {
            'list' => await directory.future,
            'invitations' => {'items': [], 'nextAfter': null},
            'history' => {
              'generation': 1,
              'latestSequence': 0,
              'lastReadSequence': 0,
              'messages': [],
            },
            'members' => [],
            _ => true,
          };
        });
        addTearDown(() => messenger.setMockMethodCallHandler(surface, null));
        await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
        await tester.pump();
        if (fromTrade) {
          await social.native(surface.name, 'snapshot', {
            'opening': 1,
            'revision': 2,
            'view': jsonEncode({
              'scope': 'group-fixture',
              'targetVersion': 2,
              'groups': true,
              'groupGeneration': 1,
              'groupTarget': 'g1',
              'groupRequested': true,
              'tradeChat': true,
              // A delayed legacy trade request cannot override this group entry.
              'tradeRequest': {'serial': 2, 'ref': 'stale-trade-peer'},
            }),
          });
          await tester.pump();
        }
        await social.native(surface.name, 'viewportActive', true);
        await tester.pump();
        final groups = MessageGroupsScope.maybeOf(
          tester.element(find.byType(DirectMessagesPage)),
        )!;
        expect(groups.selected, isNull);
        directory.complete({
          'items': [
            {
              'kind': 'GROUP',
              'spaceKey': 'g1',
              'name': 'Target group',
              'joinMode': 'INVITE_ONLY',
              'capacity': 20,
            },
          ],
          'nextAfter': null,
        });
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
        expect(
          groups.selected?.ref.key,
          'g1',
          reason:
              'operations=$operations listError=${groups.chat.listError} usable=${groups.chat.usable} groups=${groups.groups.length}',
        );
        expect(operations.where((op) => op == 'members'), hasLength(1));
        expect(find.byKey(const Key('social-spaces-draft')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      },
    );
  }
}
