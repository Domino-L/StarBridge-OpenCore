// CX-HALL-CHAT-AVATAR-074 review P1: a trade conversation read in the detached
// messages window also drops this window's messages badge at once, even when
// SCM sends no new total and the follow-up total query fails.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import 'social_window_test.dart' show Port, native;

class _ChatPort implements MarketplaceChatPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  int unreadQueries = 0;
  int reads = 0;
  int? recoveredTotal;

  @override
  bool get chatSupported => true;

  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  @override
  Future<MarketRow> chat(String operation, [MarketRow input = const {}]) async {
    switch (operation) {
      case 'conversations':
        return {
          'rows': [
            {'ref': 'peer', 'unread': 2},
            {'ref': 'other', 'unread': 1},
          ],
        };
      case 'history':
        return {
          'rows': [
            for (var id = 1; id <= 2; id++)
              {'id': id, 'mine': false, 'content': 'fixture $id'},
          ],
        };
      case 'read':
        reads++;
        return {'confirmed': true};
      case 'unread':
        unreadQueries++;
        if (recoveredTotal case final count?) return {'count': count};
        throw const MarketplaceTradeError('marketplace.unavailable');
      default:
        return {};
    }
  }
}

void main() {
  for (final mainLoadedList in [true, false]) {
    testWidgets('detached read with main list loaded: $mainLoadedList', (
      tester,
    ) async {
      const channel = MethodChannel('starbridge/messages-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (c) async => c.method == 'show' ? true : null,
      );
      final chatPort = _ChatPort();
      final trade = MarketplaceChatController(chatPort);
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: Port(),
        inbox: inbox,
        navigate: (_) async {},
        tradeChat: trade,
      );
      final detachedPort = WindowTradeChatPort(
        (op, args) => native(channel.name, 'rpc', {
          'opening': binding.snapshot['opening'],
          'scope': binding.scope,
          'op': op,
          ...args,
        }),
      );
      final detached = MarketplaceChatController(detachedPort);
      try {
        if (mainLoadedList) await trade.loadConversations();
        chatPort.pushes.add({'kind': 'unread', 'count': 3});
        expect(trade.unreadValue.value, 3);
        expect(trade.conversations, hasLength(mainLoadedList ? 2 : 0));
        await binding.open();
        await native(channel.name, 'viewportActive', {
          'opening': binding.snapshot['opening'],
          'active': true,
        });
        await native(channel.name, 'rpc', {
          'opening': binding.snapshot['opening'],
          'scope': binding.scope,
          'op': 'viewport',
          'tradeRef': 'peer',
        });
        await detached.loadConversations();
        expect(trade.conversations, hasLength(2));
        detached.setVisible(true);
        await detached.open('peer');
        await tester.pump();
        expect(detached.openConversation?['unread'], 2);
        expect(
          trade.conversations.firstWhere((r) => r['ref'] == 'peer')['unread'],
          2,
        );
        expect(trade.unreadValue.value, 3);
        expect(chatPort.reads, 0, reason: 'FIX8 open does not authorize read');
        expect(
          chatPort.unreadQueries,
          0,
          reason: 'open has no confirmed read to requery',
        );
        expect(detached.thread, hasLength(2));
        detached.activity.captureRender(detached.thread)();
        await tester.pump();
        expect(chatPort.reads, 0, reason: 'display alone is passive');
        detached.activity.userActivity();
        await tester.pumpAndSettle();
        expect(detached.openConversation?['unread'], 0);
        expect(
          trade.conversations.firstWhere((r) => r['ref'] == 'peer')['unread'],
          0,
        );
        expect(
          trade.unreadValue.value,
          3,
          reason:
              'the authoritative requery failed: keep the last server total '
              'rather than subtract a stale row count and risk hiding other '
              'conversations',
        );
        expect(
          detached.unreadValue.value,
          1,
          reason:
              'the detached window subtracts its own row from its own total',
        );
        expect(
          chatPort.reads,
          1,
          reason: 'one real detached operation owns one admitted read',
        );
        expect(
          chatPort.unreadQueries,
          2,
          reason:
              'the confirmed read makes the main window requery its '
              'authoritative total and the detached window its own; open does not',
        );
        // The main chat view has never opened. Only its pending confirmation
        // owns this short retry; recovery supplies an authoritative total.
        detached.setVisible(false);
        chatPort.recoveredTotal = 1;
        await tester.pump(const Duration(seconds: 5));
        await tester.pump();
        expect(chatPort.unreadQueries, 3);
        expect(trade.serverUnread, 1);
        expect(trade.unreadValue.value, 1);
        await tester.pump(const Duration(seconds: 70));
        expect(chatPort.unreadQueries, 3);
      } finally {
        detached.setVisible(false);
        detached.dispose();
        unawaited(detachedPort.close());
        binding.dispose();
        inbox.dispose();
        trade.setVisible(false);
        trade.dispose();
        unawaited(chatPort.pushes.close());
        await tester.pump();
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
  }
}
