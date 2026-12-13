// D394: the in-game menu draws the signed-in user's equipped chat bubble,
// static (no motion); other people stay standard.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_chat_widgets.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_motion.dart';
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
