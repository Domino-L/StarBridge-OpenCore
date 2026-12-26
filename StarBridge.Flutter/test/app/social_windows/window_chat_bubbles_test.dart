// The detached chat window draws the signed-in user's equipped chat bubble
// and, D393/D400, the shown partner's, from the selections the primary window
// forwards; without a forwarded partner selection the partner stays standard.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/app/social_windows/window_chat_bubbles.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import 'social_window_test.dart' show Port, native, row;

Future<List<ChatMessageBubble>> _openWindow(
  WidgetTester tester,
  Map<String, Object?>? bubble, {
  Map<String, Object?>? partner,
}) async {
  tester.view.physicalSize = const Size(920, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  const channel = MethodChannel('starbridge/messages-surface');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'ready') {
      return {
        'opening': 1,
        'revision': 1,
        'view': jsonEncode({
          'scope': 'fixture',
          'targetVersion': 1,
          'supportsSending': true,
          'supportsRead': true,
          'account': {'state': 'signedIn'},
          'bubble': ?bubble,
          'partnerBubble': ?partner,
          'target': encodeConversation(row),
        }),
      };
    }
    if (call.method == 'rpc') {
      final args = call.arguments as Map;
      if (args['op'] == 'history') {
        return {
          'ref': row.ref,
          'messages': [
            if (args['after'] == 0) ...[
              encodeMessage(
                DirectMessage(1, 'mine', false, '我先出发', DateTime(2026), null),
              ),
              encodeMessage(
                DirectMessage(
                  2,
                  'theirs',
                  true,
                  '收到',
                  DateTime(2026),
                  null,
                  senderUtcOffsetMinutes: -225,
                ),
              ),
            ],
          ],
          'oldest': 1,
          'latest': 2,
          'hasOlder': false,
          'state': 'friend',
          'canSend': true,
        };
      }
      if (args['op'] == 'directory') return [encodeConversation(row)];
      if (args['op'] == 'markRead') return {'through': 2, 'unread': 0};
      return true;
    }
    return null;
  });
  await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
  await tester.pumpAndSettle();
  // The window is on screen: bubbles only look up skins while visible.
  await native(channel.name, 'viewportActive', true);
  await tester.pumpAndSettle();
  return tester
      .widgetList<ChatMessageBubble>(find.byType(ChatMessageBubble))
      .toList();
}

void main() {
  test('only a well-formed bubble selection is accepted', () {
    expect(
      WindowChatBubbles.parse({'itemId': 'bubble.nightshade', 'version': 3}),
      (itemId: 'bubble.nightshade', version: 3),
    );
    expect(WindowChatBubbles.parse({'itemId': null, 'version': 4}), (
      itemId: null,
      version: 4,
    ));
    for (final bad in [
      {'itemId': 'visor.nightshade', 'version': 1},
      {'itemId': 'bubble.nightshade', 'version': -1},
      {'itemId': 7},
      'bubble.nightshade',
    ]) {
      expect(WindowChatBubbles.parse(bad), isNull, reason: '$bad');
    }
    expect(WindowChatBubbles.encode((itemId: 'bubble.verdict', version: 2)), {
      'itemId': 'bubble.verdict',
      'version': 2,
    });
  });

  test('only a well-formed partner selection is accepted', () {
    expect(
      WindowChatBubbles.parsePartner({
        'ref': 'fixture-ref',
        'itemId': 'bubble.verdict',
        'version': 2,
      }),
      ('fixture-ref', (itemId: 'bubble.verdict', version: 2)),
    );
    for (final bad in [
      {'itemId': 'bubble.verdict', 'version': 2},
      {'ref': '', 'itemId': 'bubble.verdict', 'version': 2},
      {'ref': 'x' * 65, 'itemId': 'bubble.verdict', 'version': 2},
      {'ref': WindowChatBubbles.selfRef, 'itemId': 'bubble.verdict'},
      {'ref': 'fixture-ref', 'itemId': null, 'version': 2},
      {'ref': 'fixture-ref', 'itemId': 'visor.verdict', 'version': 2},
      'fixture-ref',
    ]) {
      expect(WindowChatBubbles.parsePartner(bad), isNull, reason: '$bad');
    }
  });

  testWidgets('the forwarded partner selection skins their messages', (
    tester,
  ) async {
    final bubbles = await _openWindow(
      tester,
      {'itemId': 'bubble.nightshade', 'version': 3},
      partner: {'ref': row.ref, 'itemId': 'bubble.verdict', 'version': 2},
    );
    final own = bubbles.where((bubble) => !bubble.incoming).toList();
    final other = bubbles.where((bubble) => bubble.incoming).toList();
    expect(other, isNotEmpty);
    expect(other.every((bubble) => bubble.skin != null), isTrue);
    expect(own.every((bubble) => bubble.skin != null), isTrue);
    expect(other.first.skin, isNot(own.first.skin));
    final bindings = tester.widgetList<ChatBubbleSkinBinding>(
      find.byType(ChatBubbleSkinBinding),
    );
    expect(
      bindings.firstWhere((b) => b.senderRef == row.ref).senderUtcOffsetMinutes,
      -225,
    );
  });

  testWidgets('a partner selection for another conversation is ignored', (
    tester,
  ) async {
    final bubbles = await _openWindow(
      tester,
      null,
      partner: {'ref': 'other-ref', 'itemId': 'bubble.verdict', 'version': 2},
    );
    expect(bubbles, isNotEmpty);
    expect(bubbles.every((bubble) => bubble.skin == null), isTrue);
  });

  testWidgets('the primary forwards DM, two trade partners and DM again', (
    tester,
  ) async {
    const channel = MethodChannel('starbridge/messages-primary');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'show' ? true : null,
    );
    final asked = <String>[];
    final binding = SocialWindowBinding(
      kind: 'messages',
      messages: Port(),
      inbox: NotificationInboxController(null),
      navigate: (_) async {},
      partnerBubble: (ref) async {
        asked.add(ref);
        return (itemId: ref == 'p2' ? 'bubble.carbon' : 'bubble.verdict', version: 2);
      },
    );
    addTearDown(binding.dispose);
    Object? partner() =>
        (jsonDecode(binding.snapshot['view'] as String)
            as Map)['partnerBubble'];
    expect(partner(), isNull);
    await binding.open(target: row);
    await tester.pump();
    expect(asked, [row.ref], reason: 'asked once for the shown partner');
    expect(partner(), {
      'ref': row.ref,
      'itemId': 'bubble.verdict',
      'version': 2,
    });
    final window = WindowChatBubbles();
    addTearDown(window.dispose);
    for (final ref in ['p1', 'p2', row.ref]) {
      await native(channel.name, 'rpc', {
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
        'op': 'viewport',
        if (ref == row.ref) 'ref': ref else 'tradeRef': ref,
      });
      await tester.pump();
      final view = jsonDecode(binding.snapshot['view'] as String) as Map;
      window.accept(view['scope'], view['bubble'], view['partnerBubble']);
      window.source.enter(ref);
      await tester.pump();
      expect(window.source.itemFor(ref).value,
          ref == 'p2' ? 'bubble.carbon' : 'bubble.verdict', reason: ref);
      window.source.leave(ref);
    }
    expect(asked, [row.ref, 'p1', 'p2', row.ref]);
    binding.invalidate();
    expect(partner(), isNull, reason: 'a retired scope drops the partner');
  });

  testWidgets('own messages use the equipped bubble; others stay standard', (
    tester,
  ) async {
    final bubbles = await _openWindow(tester, {
      'itemId': 'bubble.nightshade',
      'version': 3,
    });
    final own = bubbles.where((bubble) => !bubble.incoming).toList();
    final other = bubbles.where((bubble) => bubble.incoming).toList();
    expect(own, isNotEmpty);
    expect(other, isNotEmpty);
    expect(own.every((bubble) => bubble.skin != null), isTrue);
    expect(other.every((bubble) => bubble.skin == null), isTrue);
  });

  testWidgets('without an equipped bubble every message is standard', (
    tester,
  ) async {
    final bubbles = await _openWindow(tester, null);
    expect(bubbles, isNotEmpty);
    expect(bubbles.every((bubble) => bubble.skin == null), isTrue);
  });
}
