// Partner chat package C4: SCM Core group and room messages use the client's
// chat rules — skin bindings, hover/right-click actions and replies.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/features/common/chat_reply_widgets.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/social_space_message_list.dart';

import '../friends/social_layout_test.dart' show app, size;
import 'social_spaces_page_test.dart' show SpaceFixture, action, openPage;

SocialSpaceMessage _message(
  int id,
  String body, {
  bool self = false,
  String? ref,
  String? name,
  int? offset,
  int? replyTo,
}) => SocialSpaceMessage.fromJson({
  'id': id,
  'sequence': id,
  'isSelf': self,
  'senderRef': ?ref,
  'senderName': ?name,
  'senderUtcOffsetMinutes': ?offset,
  'body': body,
  'createdAt': '2026-11-26T12:0${id % 10}:00Z',
  'replyToId': ?replyTo,
});

void main() {
  testWidgets('group and room messages group, quote replies and bind skins', (
    tester,
  ) async {
    size(tester, const Size(700, 500));
    final skins = ChatBubbleSkinSource();
    addTearDown(skins.dispose);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: ChatBubbleSkinSourceScope(
            source: skins,
            selfRef: 'self-settings',
            child: SocialSpaceMessageList(
              spaceKey: 'space',
              messages: [
                _message(1, '先集合', ref: 'peer-ref', offset: 345),
                _message(2, '五分钟后出发', ref: 'peer-ref'),
                _message(3, '收到', self: true, replyTo: 1),
                _message(4, '那条看不到了', self: true, replyTo: 99),
              ],
              names: const {'peer-ref': '远航者'},
              lastRead: 4,
              onReply: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChatBubbleSkinBinding), findsNWidgets(4));
    final bindings = tester.widgetList<ChatBubbleSkinBinding>(
      find.byType(ChatBubbleSkinBinding),
    );
    expect(bindings.map((binding) => binding.senderRef).toList().reversed, [
      'peer-ref',
      'peer-ref',
      'self-settings',
      'self-settings',
    ]);
    expect(
      bindings
          .map((binding) => binding.senderUtcOffsetMinutes)
          .toList()
          .reversed,
      [345, null, null, null],
    );
    final bubbles = tester
        .widgetList<ChatMessageBubble>(find.byType(ChatMessageBubble))
        .toList()
        .reversed
        .toList();
    expect(bubbles.map((bubble) => bubble.incoming), [
      true,
      true,
      false,
      false,
    ]);
    // Same sender within five minutes continues; the self message does not.
    expect(bubbles.map((bubble) => bubble.continued), [
      false,
      true,
      false,
      true,
    ]);
    final quotes = tester
        .widgetList<ChatReplyQuote>(find.byType(ChatReplyQuote))
        .toList();
    expect(quotes, hasLength(2));
    expect(quotes.map((quote) => (quote.author, quote.available)).toSet(), {
      ('远航者', true),
      (chatReplyCopy['member']!.$1, false),
    });
  });

  testWidgets('replying from the right-click menu sends the reply id', (
    tester,
  ) async {
    final fixture = SpaceFixture();
    addTearDown(fixture.close);
    await openPage(tester, fixture);
    await tester.tap(find.text('训练组队'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('先集合'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-menu-reply')));
    await tester.pumpAndSettle();
    expect(find.byType(ChatReplyStrip), findsOneWidget);

    await tester.enterText(action('draft'), '收到');
    await tester.pump();
    await tester.tap(action('send'));
    await tester.pumpAndSettle();
    final sent = fixture.operations('send').single;
    expect(sent.payload['replyToId'], 903);
    expect(find.byType(ChatReplyStrip), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
