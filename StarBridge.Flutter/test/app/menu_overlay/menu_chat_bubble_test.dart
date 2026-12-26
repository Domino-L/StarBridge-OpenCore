// D393/D394: both sides resolve their own static menu bubble.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_chat_widgets.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_history.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_motion.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../../features/friends/social_layout_test.dart' show app, size;

Map<String, Object?> _ready([Object? bubble]) => {
  'state': 'ready',
  'name': '远航者',
  'rows': const [],
  'messages': const [],
  'request': false,
  'hasOlder': false,
  'olderPage': false,
  'bubbleItem': ?bubble,
};

void main() {
  testWidgets('DM history uses the partner plate only for incoming messages', (
    tester,
  ) async {
    size(tester, const Size(960, 720));
    Future<void> show(Object item) async {
      final view = MenuCommsView.parse(jsonEncode({
        ..._ready('bubble.nightshade'),
        'partnerBubbleItem': item,
        'messages': [
          for (final incoming in [true, false])
            {
              'incoming': incoming,
              'text': incoming ? '北门集合' : '收到',
              'time': '2026-12-19T20:14:00Z',
              'attachment': false,
            },
        ],
      }));
      await tester.pumpWidget(app(MenuCommsHistory(
        view: view,
        active: true,
        onAction: (_, _) {},
      )));
      await tester.pumpAndSettle();
    }

    await show('bubble.carbon');
    final finder = find.byType(ChatMessageBubble);
    ChatMessageBubble bubble(bool incoming) => tester
        .widgetList<ChatMessageBubble>(finder)
        .singleWhere((b) => b.incoming == incoming);
    final carbon = ChatBubbleSkins.lookup(
      'bubble.carbon',
      tester.element(finder.first),
    )!.paintPlate;
    expect(carbon, isNotNull);
    expect(bubble(true).skin?.paintPlate, same(carbon));
    expect(bubble(false).skin, isNotNull);
    expect(bubble(false).skin?.paintPlate, isNull);
    expect(find.byType(ChatBubbleMotion), findsNothing);
    await show('bubble.unknown');
    expect(bubble(true).skin, isNull);
    await show(7);
    expect(bubble(true).skin, isNull);
  });

  test('the private-message view carries only a valid bubble item', () {
    String? item(Object? raw) =>
        MenuCommsView.parse(jsonEncode(_ready(raw))).bubbleItem;
    expect(item('bubble.nightshade'), 'bubble.nightshade');
    expect(item(null), isNull);
    expect(item('visor.nightshade'), isNull);
    expect(item('bubble.${'x' * 80}'), isNull);
    expect(item(7), isNull);
  });

  testWidgets('own menu messages use the equipped bubble, static', (
    tester,
  ) async {
    size(tester, const Size(700, 400));
    await tester.pumpWidget(
      app(
        const Column(
          children: [
            MenuChatMessage(
              incoming: true,
              sender: '远航者',
              time: '20:14',
              child: Text('北门集合'),
            ),
            MenuChatMessage(
              incoming: false,
              sender: '我',
              time: '20:15',
              bubbleItem: 'bubble.nightshade',
              child: Text('收到'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bubbles = tester
        .widgetList<ChatMessageBubble>(find.byType(ChatMessageBubble))
        .toList();
    expect(bubbles.singleWhere((b) => b.incoming).skin, isNull);
    expect(bubbles.singleWhere((b) => !b.incoming).skin, isNotNull);
    expect(bubbles.every((b) => b.legacyLayout), isTrue);
    expect(
      find.byType(ChatBubbleMotion),
      findsNothing,
      reason: 'the menu never animates bubbles',
    );
    expect(tester.takeException(), isNull);
  });
}
