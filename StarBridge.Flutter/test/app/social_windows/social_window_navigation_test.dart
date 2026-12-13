import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import 'social_window_test.dart' as social;
import '../../features/friends/social_layout_test.dart' show size, loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  for (final kind in ['messages', 'notifications']) {
    test('$kind rejects retired main-window social navigation', () async {
      final channel = MethodChannel('starbridge/$kind-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'show',
      );
      final navigations = <String>[];
      var friendWindows = 0;
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: kind,
        messages: social.Port(),
        inbox: inbox,
        navigate: (route) async => navigations.add(route),
        openFriendsWindow: () async => friendWindows++,
      );
      addTearDown(() {
        binding.dispose();
        inbox.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      expect(await binding.open(), isTrue);
      final identity = {
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
      };
      for (final route in ['/friends', '/notifications', '/messages', '/messages?section=trade']) {
        await expectLater(
          social.native(channel.name, 'rpc', {
            ...identity,
            'op': 'navigate',
            'route': route,
          }),
          throwsA(
            isA<PlatformException>().having(
              (error) => error.code,
              'code',
              'window.invalid',
            ),
          ),
        );
      }
      expect(navigations, isEmpty);
      if (kind == 'messages') {
        expect(
          await social.native(channel.name, 'rpc', {
            ...identity,
            'op': 'openFriendsWindow',
          }),
          isTrue,
        );
        expect(friendWindows, 1);
        expect(navigations, isEmpty);
      }
    });
  }

  testWidgets(
    'messages add-friend intent and back button open the friends window',
    (tester) async {
      size(tester, const Size(1000, 800));
      const channel = MethodChannel('starbridge/messages-surface');
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'ready') {
          return {
            'opening': 1,
            'revision': 1,
            'view': jsonEncode({'scope': 'window-fixture', 'targetVersion': 0}),
          };
        }
        if (call.method == 'rpc' &&
            (call.arguments as Map)['op'] == 'directory') {
          return [];
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await tester.pumpAndSettle();
      final page = find.byType(DirectMessagesPage);
      expect(page, findsOneWidget);
      Actions.invoke(
        tester.element(page),
        const OpenDestinationIntent('/friends'),
      );
      await tester.pumpAndSettle();
      expect(
        calls.where(
          (call) =>
              call.method == 'rpc' &&
              (call.arguments as Map)['op'] == 'openFriendsWindow',
        ),
        hasLength(1),
      );
      await tester.tap(find.byKey(const ValueKey('chat-back-friends')));
      await tester.pumpAndSettle();
      expect(
        calls.where(
          (call) =>
              call.method == 'rpc' &&
              (call.arguments as Map)['op'] == 'openFriendsWindow',
        ),
        hasLength(2),
      );
      expect(
        calls.where(
          (call) =>
              call.method == 'rpc' &&
              (call.arguments as Map)['op'] == 'navigate',
        ),
        isEmpty,
      );
      final module = tester.widget<DirectMessagesPage>(page).sharedModule!;
      module.editDraft('Unsent fixture draft');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-back-friends')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-leave-keep')), findsOneWidget);
      expect(
        calls.where(
          (call) =>
              call.method == 'rpc' &&
              (call.arguments as Map)['op'] == 'openFriendsWindow',
        ),
        hasLength(2),
      );
      await tester.tap(find.byKey(const ValueKey('chat-leave-keep')));
      await tester.pumpAndSettle();
      expect(module.hasDraft, isTrue);
      await tester.tap(find.byKey(const ValueKey('chat-back-friends')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-leave-discard')));
      await tester.pumpAndSettle();
      // Opening friends leaves the chat and its draft available in this window.
      expect(module.hasDraft, isTrue);
      expect(
        calls.where(
          (call) =>
              call.method == 'rpc' &&
              (call.arguments as Map)['op'] == 'openFriendsWindow',
        ),
        hasLength(3),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final persisted in [false, true]) {
    testWidgets(
      'friends handoff waits for D637 draft flush persisted=$persisted',
      (tester) async {
        size(tester, const Size(1000, 800));
        const channel = MethodChannel('starbridge/messages-surface');
        final flush = Completer<bool>();
        final operations = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'ready') {
            return {
              'opening': 1,
              'revision': 1,
              'view': jsonEncode({
                'scope': 'draft-owner',
                'targetVersion': 0,
                'drafts': true,
              }),
            };
          }
          if (call.method != 'rpc') return true;
          final op = (call.arguments as Map)['op'] as String;
          operations.add(op);
          if (op == 'directory') return [];
          if (op == 'draftFlush') return flush.future;
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('chat-back-friends')));
        await tester.pumpAndSettle();
        expect(operations.where((op) => op == 'draftFlush'), hasLength(1));
        expect(operations, isNot(contains('openFriendsWindow')));
        flush.complete(persisted);
        await tester.pumpAndSettle();
        expect(
          operations.where((op) => op == 'openFriendsWindow'),
          hasLength(persisted ? 1 : 0),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
