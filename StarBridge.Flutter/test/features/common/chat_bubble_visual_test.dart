import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/features/common/organization_holo.dart';
import 'package:starbridge_flutter/features/communities/community_chat_panel.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/party_rooms/room_chat_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_chat_panel.dart';

import '../communities/community_chat_test.dart' show ChatDetailFake;
import '../friends/social_layout_test.dart'
    show app, chatVisualFile, expectMessageSkin, loadFonts, size;

final _captureEnabled =
    (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty;
final _time = DateTime.utc(2026, 11, 26, 12);
const _viewport = Size(1000, 760);

const _communityRows = [
  ('Example Aster', 'd', 'Meet at the north gate.', false),
  ('Example Aster', 'd', 'I will bring the route notes.', false),
  ('Example Rowan', 'e', 'The lookout is ready.', false),
  ('Example Jules', 'f', 'I will wait by the hangar.', true),
  ('Example Sage', 'b', 'See you all at the gate.', false),
];

Future<void> _capture(WidgetTester tester, Finder finder, String name) async {
  if (!_captureEnabled) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
  expect(boundary.size, _viewport);
  final written = await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = chatVisualFile(name);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      return true;
    } finally {
      image.dispose();
    }
  });
  expect(written, isTrue);
}

void _expectDefaultBubbles(int count) {
  final bubbles = find.byType(ChatMessageBubble);
  expect(bubbles, findsNWidgets(count));
  for (final element in bubbles.evaluate()) {
    final bubble = element.widget as ChatMessageBubble;
    expect(bubble.skin, isNull);
    final decoration = ChatBubbleSkin.of(element).decoration(
      mine: !bubble.incoming,
      first: !bubble.continued,
    );
    expect(
      find.descendant(
        of: find.byWidget(bubble),
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.decoration == decoration,
        ),
      ),
      findsOneWidget,
    );
  }
}

Future<Finder> _showSurface(WidgetTester tester, Widget child) async {
  size(tester, _viewport);
  final key = GlobalKey();
  await tester.pumpWidget(RepaintBoundary(key: key, child: app(child)));
  await tester.pumpAndSettle();
  return find.byKey(key);
}

void main() {
  setUpAll(() async {
    if (_captureEnabled) await loadFonts();
  });

  testWidgets('dark private conversation shows both sides in sequence', (
    tester,
  ) async {
    final port = _ExampleDirectChat();
    final capture = await _showSurface(
      tester,
      DirectMessagesPage(
        createPort: () => port,
        initialConversation: port.target,
        onBack: () {},
      ),
    );
    try {
      _expectDefaultBubbles(6);
      final first = find.text('Are we still meeting at noon?');
      final followUp = find.text('I have the route ready.');
      expect(first, findsOneWidget);
      expect(followUp, findsOneWidget);
      expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(followUp).dy));
      final bubbles = tester.widgetList<ChatMessageBubble>(
        find.byType(ChatMessageBubble),
      );
      expect(bubbles.where((bubble) => bubble.incoming), hasLength(3));
      expect(bubbles.where((bubble) => !bubble.incoming), hasLength(3));
      await _capture(tester, capture, 'chat-bubble-dm-dark.png');
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('dark room conversation shows multiple example senders', (
    tester,
  ) async {
    final module = RoomChatModule(
      _ExampleRoomChat(),
      interval: const Duration(hours: 1),
    )..setRoom('example');
    try {
      final capture = await _showSurface(tester, RoomChatPanel(module: module));
      _expectDefaultBubbles(4);
      expect(
        tester.widgetList<ChatMessageBubble>(find.byType(ChatMessageBubble))
            .where((bubble) => bubble.incoming)
            .map((bubble) => bubble.sender),
        unorderedEquals(['Example Aster', 'Example Rowan', 'Example Sage']),
      );
      await _capture(tester, capture, 'chat-bubble-room-dark.png');
    } finally {
      await tester.pumpWidget(const SizedBox());
      module.dispose();
    }
  });

  for (final skinned in [false, true]) {
    final name = skinned ? 'community-skinned' : 'community';
    testWidgets('dark $name conversation renders expected sender skins', (
      tester,
    ) async {
      const selected = 'fixture-amber-border';
      final port = ChatDetailFake()..pageOverride = _communityPage();
      ChatBubbleSkin? amberSkin;
      final source = ChatBubbleSkinSource(
        lookup: (refs) async => {
          if (skinned && refs.contains('d' * 32))
            'd' * 32: (itemId: selected, version: 1),
        },
        resolve: (id, context) {
          if (id != selected) return null;
          final base = ChatBubbleSkin.of(context);
          return amberSkin ??= ChatBubbleSkin(
            ownFill: base.ownFill,
            ownBorder: base.ownBorder,
            otherFill: base.otherFill,
            otherBorder: const Color(0xffffb454),
            timeColor: base.timeColor,
          );
        },
      );
      addTearDown(source.dispose);
      try {
        final capture = await _showSurface(
          tester,
          OrganizationHolo(
            child: ChatBubbleSkinSourceScope(
              source: source,
              child: CommunityChatPanel(
                port: port,
                targetRef: 'a' * 32,
                name: 'Example Organization',
                onBack: () {},
              ),
            ),
          ),
        );
        final bubbles = find.byType(ChatMessageBubble);
        expect(bubbles, findsNWidgets(_communityRows.length));
        expect(
          tester.widgetList<ChatMessageBubble>(bubbles).where((b) => b.continued),
          hasLength(1),
        );
        final first = _communityRows.first.$3;
        final aster = find.ancestor(of: find.text(first), matching: bubbles);
        final applied = tester.widget<ChatMessageBubble>(aster).skin;
        if (skinned) {
          expect(applied?.otherBorder, const Color(0xffffb454));
          expect(
            applied!.otherBorder,
            isNot(ChatBubbleSkin.of(tester.element(aster)).otherBorder),
          );
        } else {
          _expectDefaultBubbles(_communityRows.length);
        }
        for (final (_, ref, message, _) in _communityRows) {
          expectMessageSkin(tester, message, ref == 'd' ? applied : null);
        }
        await _capture(
          tester,
          capture,
          'chat-bubble-$name-dark.png',
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}

final class _ExampleDirectChat implements DirectMessagesPort {
  final target = Conversation(
    'a' * 32,
    'Example Aster',
    'I will see you there.',
    _time,
    0,
    'friend',
    conversationKey: 'a' * 64,
  );

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<List<Conversation>> directory() async => [target];

  @override
  Future<DirectPage> history(String ref, {int before = 0, int after = 0}) async {
    const rows = [
      (true, 'Are we still meeting at noon?'),
      (true, 'I have the route ready.'),
      (false, 'Yes, the north gate works.'),
      (false, 'I will bring the spare supplies.'),
      (true, 'Great, I will be there early.'),
      (false, 'I will see you there.'),
    ];
    return DirectPage(
      ref,
      [
        for (final (i, (incoming, message)) in rows.indexed)
          if (i + 1 > after)
            DirectMessage(
              i + 1,
              'example-$i',
              incoming,
              message,
              _time.add(Duration(minutes: i)),
              null,
            ),
      ],
      after == 0 ? 1 : 0,
      rows.length,
      false,
      'friend',
    );
  }

  @override
  void cancel() {}

  @override
  Future<void> close() async {}
}

final class _ExampleRoomChat implements RoomChatPort {
  @override
  bool get available => true;

  @override
  Future<RoomChatPage> read(String roomId, {int after = 0, int before = 0}) async {
    const rows = [
      ('Example Aster', 'Room check: everyone ready?'),
      ('Example Rowan', 'Ready at the north gate.'),
      ('Example Jules', 'I am bringing the spare kits.'),
      ('Example Sage', 'Copy. We leave in five.'),
    ];
    return RoomChatPage(
      [
        for (final (i, (sender, message)) in rows.indexed)
          if (i + 1 > after)
            RoomChatMessage(
              sequence: i + 1,
              id: 'room-example-$i',
              sender: sender,
              text: message,
              time: _time.add(Duration(minutes: i)),
              isSelf: i == 2,
            ),
      ],
      rows.length,
      false,
    );
  }

  @override
  Future<RoomChatMessage> send(String roomId, String text) async {
    throw UnsupportedError('Read-only room fixture');
  }
}

CommunityChatPage _communityPage() => CommunityChatPage.parse({
  'schemaVersion': 1,
  'targetRef': 'a' * 32,
  'unreadCount': 0,
  'oldestSequence': 1,
  'latestSequence': _communityRows.length,
  'canSend': true,
  'hasOlder': false,
  'serverTime': _time.add(const Duration(minutes: 5)).toIso8601String(),
  'messages': [
    for (final (i, (sender, ref, message, mine)) in _communityRows.indexed)
      {
        'sequence': i + 1,
        'messageRef': (i + 1).toRadixString(16).padLeft(32, '0'),
        'senderRef': ref * 32,
        'senderCallsign': sender,
        'senderGameId': '',
        'senderRoleTitle': 'Member',
        'senderRoleColor': '#29AFFF',
        'text': message,
        'createdAt': _time.add(Duration(minutes: i)).toIso8601String(),
        'isSelf': mine,
        'hasAvatar': false,
        'hasAttachment': false,
      },
  ],
});
