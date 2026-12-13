import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_motion.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';

import '../friends/social_layout_test.dart' show app;

const testSkin = ChatBubbleSkin(
  ownFill: Color(0xff103052),
  ownBorder: Color(0xff205884),
  otherFill: Color(0xff47261a),
  otherBorder: Color(0xff884525),
  timeColor: Color(0xffefffe3),
);

const scopedSkin = ChatBubbleSkin(
  ownFill: Color(0xff2f3041),
  ownBorder: Color(0xff605474),
  otherFill: Color(0xff4e2639),
  otherBorder: Color(0xff924770),
  timeColor: Color(0xffe0efe3),
);

const movingSkin = ChatBubbleSkin(
  ownFill: Color(0xff103052),
  ownBorder: Color(0xff205884),
  otherFill: Color(0xff47261a),
  otherBorder: Color(0xff884525),
  timeColor: Color(0xffefffe3),
  motion: ChatBubbleMotionDescription(sweepColor: Color(0xffabcdef)),
);

Finder bubbleDecoration(BoxDecoration decoration, {Finder? within}) {
  final matching = find.byWidgetPredicate(
    (widget) => widget is Container && widget.decoration == decoration,
  );
  return within == null
      ? matching
      : find.descendant(of: within, matching: matching);
}

ChatMessageBubble message({
  ChatBubbleSkin? skin,
  Object? motionId,
  DateTime? sentAt,
}) => ChatMessageBubble(
  incoming: true,
  sender: 'Sender',
  time: '12:00',
  skin: skin,
  motionId: motionId,
  sentAt: sentAt,
  avatarWidget: const SizedBox(width: 36, height: 36),
  child: const Text('Message'),
);

void main() {
  testWidgets('trade bubble keeps its layout and ignores the skin source', (
    tester,
  ) async {
    const trade = TradeChatBubble({'content': 'Trade message', 'mine': true});
    final decoration = find.descendant(
      of: find.byType(TradeChatBubble),
      matching: find.byWidgetPredicate(
        (widget) => widget is Container && widget.decoration is BoxDecoration,
      ),
    );
    await tester.pumpWidget(app(trade));
    await tester.pumpAndSettle();
    final before = tester.widget<Container>(decoration).decoration;
    final bounds = tester.getRect(decoration);
    var reads = 0;
    final source = ChatBubbleSkinSource(
      lookup: (refs) async {
        reads++;
        return {
          for (final ref in refs) ref: (itemId: 'trade-test', version: 1),
        };
      },
      resolve: (_, _) => testSkin,
    );
    addTearDown(source.dispose);
    await tester.pumpWidget(
      app(
        ChatBubbleSkinSourceScope(
          source: source,
          selfRef: 'trade-fixture',
          child: trade,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Container>(decoration).decoration, before);
    expect(tester.getRect(decoration), bounds);
    expect(find.byType(ChatMessageBubble), findsNothing);
    expect(reads, 0);
  });
  testWidgets('explicit skin wins over scope and missing skin uses scope', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        ChatBubbleSkinScope(
          skin: scopedSkin,
          child: message(skin: testSkin),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      bubbleDecoration(testSkin.decoration(mine: false, first: true)),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(find.text('12:00')).style!.color,
      testSkin.timeColor,
    );
    await tester.pumpWidget(
      app(ChatBubbleSkinScope(skin: scopedSkin, child: message())),
    );
    await tester.pumpAndSettle();
    expect(
      bubbleDecoration(scopedSkin.decoration(mine: false, first: true)),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(find.text('12:00')).style!.color,
      scopedSkin.timeColor,
    );
  });

  testWidgets('reduced motion keeps a dynamic skin static', (tester) async {
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: message(skin: movingSkin),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      bubbleDecoration(movingSkin.decoration(mine: false, first: true)),
      findsOneWidget,
    );
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('only visible messages animate and remounts stay static', (
    tester,
  ) async {
    final scroll = ScrollController();
    final revision = ValueNotifier(0);
    final reads = <List<String>>[];
    final source = ChatBubbleSkinSource(
      lookup: (refs) async {
        reads.add(refs);
        return {};
      },
    );
    addTearDown(scroll.dispose);
    addTearDown(revision.dispose);
    addTearDown(source.dispose);
    await tester.pumpWidget(
      app(
        ChatBubbleSkinSourceScope(
          source: source,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: 220,
              child: ListView(
                controller: scroll,
                scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                children: [
                  const SizedBox(height: 400),
                  ValueListenableBuilder(
                    valueListenable: revision,
                    builder: (_, value, _) => ChatBubbleSkinBinding(
                      key: ValueKey(value),
                      senderRef: 'visible-author',
                      // D392: only a message sent in the last 20 s enters.
                      builder: (_, _) => message(
                        skin: movingSkin,
                        motionId: 'one',
                        sentAt: DateTime.now(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 600),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(ChatMessageBubble, skipOffstage: false), findsOneWidget);
    expect(reads, isEmpty);
    expect(tester.hasRunningAnimations, isFalse);
    scroll.jumpTo(400);
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pump(const Duration(milliseconds: 70));
    expect(reads, [
      ['visible-author'],
    ]);
    scroll.jumpTo(0);
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    scroll.jumpTo(400);
    await tester.pumpAndSettle();
    final motion = find.byType(ChatBubbleMotion);
    final before = tester.state(motion);
    // Keep the viewport and AnimatedTheme mounted when replacing the bubble.
    revision.value++;
    await tester.pump();
    expect(find.byKey(const ValueKey(1)), findsOneWidget);
    expect(tester.state(motion), isNot(same(before)));
    expect(scroll.offset, 400);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(const Duration(milliseconds: 70));
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
