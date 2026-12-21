import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_chat_widgets.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_motion.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sender_offset.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sky.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

final _at = DateTime.utc(2026, 7, 1, 22, 5);
final _reader = _at.toLocal().timeZoneOffset;
final _other = _reader == const Duration(hours: 8)
    ? const Duration(hours: 9)
    : const Duration(hours: 8);

final _globe = find.byWidgetPredicate(
  (w) => w is StarBridgeIcon && w.semantic == StarBridgeIconSemantic.localTime,
);

void main() {
  testWidgets('registry returns the timed painter and theme time color', (
    tester,
  ) async {
    for (final light in [false, true]) {
      await tester.pumpWidget(
        scopedApp(
          Builder(
            builder: (context) {
              final base = ChatBubbleSkins.lookup('bubble.sky', context)!;
              expect(base.paintPlate, isNotNull);
              expect(base.timeColor, context.tokens.colors.textSecondary);
              final dawn = base.timed!(_at, const Duration(hours: 8), true);
              expect(dawn.otherFill, skyColors(SkySegment.dawn, !light).top);
              expect(dawn.motion?.flowPaint, isNotNull);
              expect(dawn.timeColor, base.timeColor);
              expect(
                base.timed!(_at, Duration.zero, false).ownFill,
                skyColors(SkySegment.night, !light).top,
              );
              return const SizedBox.shrink();
            },
          ),
          InteractionSuite.standard,
          light: light,
        ),
      );
    }
  });

  test('sky shop copy and plain clock labels in all three languages', () {
    const item = PointsCatalogItem(
      id: 'bubble.sky',
      kind: PointsItemKind.chatBubble,
    );
    for (final (locale, name, blurb, hint) in const [
      (
        Locale('zh', 'CN'),
        '天色',
        '按发消息那一刻当地的时间画天色，清晨、正午、黄昏、深夜各不相同',
        '对方当地 {time}',
      ),
      (
        Locale('zh', 'TW'),
        '天色',
        '依發訊息那一刻當地的時間畫天色，清晨、正午、黃昏、深夜各不相同',
        '對方當地 {time}',
      ),
      (
        Locale('en', 'US'),
        'Sky Hours',
        "Painted with the sky at the sender's local time: dawn, noon, dusk and night all differ.",
        'Their local time {time}',
      ),
    ]) {
      final strings = AppStrings.resolve(locale);
      final look = PointsItemPresentation.forItem(item, strings);
      expect(look.name, name);
      expect(look.blurb, blurb);
      expect(look.useLabel, strings.text('points.shop.equipBubble'));
      expect(strings.text('chat.senderLocalTime'), hint);
    }
    expect(item.price, isNull);
  });

  testWidgets('own, unresolved, equal and missing instants never hint', (
    tester,
  ) async {
    final calls = <(DateTime, Duration, bool)>[];
    final offset = ValueNotifier<ChatBubbleOffsets>((
      zone: _other,
      sky: _other,
    ));
    addTearDown(offset.dispose);
    for (final (incoming, known, at, timed) in [
      (false, _other, _at, true),
      (true, null, _at, true),
      (true, _reader, _at, true),
      (true, _other, null, true),
      (true, _reader, _at, false),
      (false, _other, _at, false),
      (true, null, _at, false),
    ]) {
      offset.value = (zone: known, sky: known);
      calls.clear();
      await tester.pumpWidget(
        _message(
          offset,
          incoming,
          at,
          timed
              ? (instant, zone, other) {
                  calls.add((instant, zone, other));
                }
              : null,
        ),
      );
      // Localizations load asynchronously; the bubble builds on the next frame.
      await tester.pump();
      if (timed && at != null) {
        expect(calls, isNotEmpty);
        expect(calls, everyElement((at, _reader, incoming)));
      } else {
        expect(calls, isEmpty);
      }
      expect(find.byType(StarBridgeTooltip), findsNothing);
      expect(_globe, findsNothing);
      expect(find.text('22:05'), findsOneWidget);
    }
  });

  testWidgets(
    'incoming resolves late and the time hover shows only HH:mm across midnight',
    (tester) async {
      final offset = ValueNotifier<ChatBubbleOffsets>((zone: null, sky: null));
      addTearDown(offset.dispose);
      final calls = <(DateTime, Duration, bool)>[];
      await tester.pumpWidget(
        _message(offset, true, _at, (at, zone, incoming) {
          calls.add((at, zone, incoming));
        }),
      );
      await tester.pump();
      expect(calls.last, (_at, _reader, true));
      expect(find.byType(StarBridgeTooltip), findsNothing);
      offset.value = (zone: _other, sky: _other);
      await tester.pumpAndSettle();
      expect(calls.last, (_at, _other, true));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('22:05')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(
        find.text(_other.inHours == 8 ? '对方当地 06:05' : '对方当地 07:05'),
        findsOneWidget,
      );
    },
  );

  testWidgets('a compact legacy row never gets a globe even with a profile', (
    tester,
  ) async {
    final offset = ValueNotifier<ChatBubbleOffsets>((
      zone: _other,
      sky: _other,
    ));
    addTearDown(offset.dispose);
    await tester.pumpWidget(
      scopedApp(
        ChatBubbleSenderOffset(
          notifier: offset,
          child: ChatMessageBubble(
            incoming: true,
            sender: '成员',
            time: '22:05',
            sentAt: _at,
            legacyLayout: true,
            compact: true,
            child: const Text('正文'),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    expect(_globe, findsNothing);
    expect(find.byType(StarBridgeTooltip), findsNothing);
  });

  testWidgets('narrow menu passes the instant and never runs motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      scopedApp(
        SizedBox(
          width: 300,
          child: MenuChatMessage(
            incoming: false,
            sender: '我',
            time: '22:05',
            sentAt: _at,
            bubbleItem: 'bubble.sky',
            child: const Text('正文'),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    final bubble = tester.widget<ChatMessageBubble>(
      find.byType(ChatMessageBubble),
    );
    expect(bubble.compact && bubble.legacyLayout, isTrue);
    expect(bubble.sentAt, _at);
    expect(bubble.skin?.timed, isNotNull);
    expect(
      find.descendant(
        of: find.byType(ChatMessageBubble),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container && widget.padding == bubble.skin!.padding,
        ),
      ),
      findsOneWidget,
    );
    expect(find.byType(ChatBubbleMotion), findsNothing);
    expect(find.byType(StarBridgeTooltip), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy painter resolves exactly once for the send instant', (
    tester,
  ) async {
    final calls = <(DateTime, Duration, bool)>[];
    await tester.pumpWidget(
      scopedApp(
        Builder(
          builder: (context) {
            final base = ChatBubbleSkins.lookup('bubble.sky', context)!;
            return ChatMessageBubble(
              legacyLayout: true,
              compact: true,
              incoming: false,
              sender: '我',
              time: '22:05',
              sentAt: _at,
              skin: base.withTiming((at, offset, incoming) {
                calls.add((at, offset, incoming));
                return base.timed!(at, offset, incoming);
              }),
              child: const Text('正文'),
            );
          },
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pump();
    expect(calls, [(_at, _reader, false)]);
    expect(find.byType(ChatBubbleMotion), findsNothing);
  });
}

Widget _message(
  ValueNotifier<ChatBubbleOffsets> offset,
  bool incoming,
  DateTime? at,
  void Function(DateTime, Duration, bool)? observe,
) => scopedApp(
  ChatBubbleSenderOffset(
    notifier: offset,
    child: Builder(
      builder: (context) {
        final base = ChatBubbleSkin.standard(context);
        return ChatMessageBubble(
          incoming: incoming,
          sender: '发送者',
          time: '22:05',
          avatarWidget: const SizedBox.shrink(),
          sentAt: at,
          skin: observe == null
              ? base
              : base.withTiming((instant, zone, other) {
                  observe(instant, zone, other);
                  return base;
                }),
          child: const Text('正文'),
        );
      },
    ),
  ),
  InteractionSuite.standard,
);
