import 'package:starbridge_flutter/app/routing/chat_window_entry.dart';
// SCM station messages in the notification center (CX-04) open 我的交易 and
// 交易消息; the shell hands the `section` to the destination.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../../design_system/interaction/interaction_batch3dl_test.dart'
    show Inbox, notice;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

void main() {
  testWidgets('trade notices open the referenced trade or the trades list', (
    t,
  ) async {
    size(t, const Size(1100, 950));
    const tradeRef = '0123456789abcdef0123456789abcdef';
    final inbox = Inbox()
      ..items = [
        InboxItem.parse({
          'reference': '0123456789abcdef0123456789abcdee',
          'category': 'trade',
          'priority': 'action_required',
          'title': '收到交易评价',
          'body': '用户 Pilot12345 对您的订单物品【物品名】',
          'createdAt': '2026-11-22T00:00:00Z',
          'read': false,
          'actionTarget': 'marketplace_trade',
          'actionLabel': 'Open',
          'isAvailable': true,
          'actionEntityId': tradeRef,
        }),
        notice('trade', 'marketplace_trade'),
        notice('chat', 'marketplace_chat'),
      ];
    addTearDown(inbox.dispose);
    await t.pumpWidget(
      scopedApp(
        NativeViewportScope(
          active: false,
          child: Actions(
            actions: {
              OpenChatWindowIntent: CallbackAction<OpenChatWindowIntent>(
                onInvoke: (intent) {
                  expect(intent.trade, isTrue);
                  inbox.order.add('chat-window:trade');
                  return null;
                },
              ),
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) {
                  inbox.order.add(intent.route);
                  return null;
                },
              ),
            },
            child: NotificationInboxPage(controller: inbox),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.pumpAndSettle();
    for (final ref in ['0123456789abcdef0123456789abcdee', 'trade', 'chat']) {
      final destination = find.byKey(
        ValueKey(('notification-destination', ref)),
      );
      await t.ensureVisible(destination);
      await t.tap(destination);
      await t.pumpAndSettle();
    }
    expect(inbox.order, [
      'read',
      '/marketplace?section=trade:$tradeRef',
      'read',
      '/marketplace?section=trades',
      'read',
      'chat-window:trade',
    ]);
    await t.pumpWidget(const SizedBox());
  });
}
