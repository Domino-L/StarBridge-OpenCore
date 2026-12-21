import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_avatar.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/party_rooms/room_chat_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_chat_panel.dart';

import '../friends/social_layout_test.dart'
    show app, chatVisualFile, loadFonts, size;

final _start = DateTime(2026, 11, 25, 23, 56);
final _peer = 'a' * 32, _other = 'b' * 32, _self = 'c' * 32;
const _lines = [
  'Meet at the north gate.',
  'I have the route notes.',
  'Bring a spare kit.',
  'I will be there.',
  'See you soon.',
  'The gate is open.',
  'Copy, on my way.',
  'I have the supplies.',
  'The team is ready.',
  'Next stop is the hangar.',
];

DirectMessage _dm(
  int index,
  int minute, {
  bool incoming = true,
  String kind = 'player',
}) => DirectMessage(
  index + 1,
  'dm-$index',
  incoming,
  _lines[index],
  _start.add(Duration(minutes: minute)),
  null,
  kind: kind,
);

RoomChatMessage _room(
  int index,
  int minute, {
  bool own = false,
  bool other = false,
  bool omitRef = false,
  String kind = 'player',
}) => RoomChatMessage(
  sequence: index + 1,
  id: 'room-$index',
  sender: own
      ? 'Example Jules'
      : other
      ? 'Example Rowan'
      : 'Example Aster',
  text: _lines[index],
  time: _start.add(Duration(minutes: minute)),
  isSelf: own,
  userRef: omitRef
      ? null
      : own
      ? _self
      : other
      ? _other
      : _peer,
  kind: kind,
);

ChatMessageBubble _expectRow(
  WidgetTester tester,
  String id, {
  required bool continued,
  bool showsName = true,
}) {
  final row = find.byKey(ValueKey(id));
  final bubble = tester.widget<ChatMessageBubble>(row);
  expect(bubble.continued, continued, reason: id);
  expect(
    find.descendant(of: row, matching: find.byType(ChatAvatar)),
    continued ? findsNothing : findsOneWidget,
    reason: id,
  );
  // A one-character sender such as 我 can also be the avatar's initial.
  final names = find.descendant(of: row, matching: find.text(bubble.sender));
  expect(
    names.evaluate().where(
      (e) => e.findAncestorWidgetOfExactType<ChatAvatar>() == null,
    ),
    continued || !showsName ? isEmpty : hasLength(1),
    reason: id,
  );
  expect(
    find.descendant(of: row, matching: find.text(bubble.time)),
    findsOneWidget,
  );
  return bubble;
}

DirectMessagesPage _directPanel(
  _DirectFixture port, {
  DirectMessagesModule? module,
}) => DirectMessagesPage(
  createPort: () => port,
  sharedModule: module,
  initialConversation: port.target,
  onBack: () {},
);

void main() {
  final captureEnabled =
      (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty;

  setUpAll(() async {
    if (captureEnabled) await loadFonts();
  });

  testWidgets('direct groups restart at unread, midnight, elapsed time, '
      'another speaker and non-player messages', (tester) async {
    final port = _DirectFixture([
      _dm(0, 0),
      _dm(1, 1),
      _dm(2, 2),
      _dm(3, 3),
      _dm(4, 4),
      _dm(5, 10),
      _dm(6, 11, incoming: false),
      _dm(7, 12, incoming: false),
      _dm(8, 13, incoming: false, kind: 'recalled'),
      _dm(9, 14, incoming: false),
    ], unread: 3);
    size(tester, const Size(1000, 1200));
    await tester.pumpWidget(app(_directPanel(port)));
    await tester.pumpAndSettle();
    const expected = [
      false,
      true,
      true,
      false,
      false,
      false,
      false,
      true,
      false,
      false,
    ];
    for (final (index, continued) in expected.indexed) {
      _expectRow(
        tester,
        'dm-$index',
        continued: continued,
        showsName: index < 6,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sending and failed direct rows continue a delivered own row', (
    tester,
  ) async {
    final port = _DirectFixture([
      DirectMessage(1, 'sent', false, 'Delivered.', DateTime.now(), null),
    ]);
    final module = DirectMessagesModule(port);
    try {
      size(tester, const Size(1000, 760));
      await tester.pumpWidget(app(_directPanel(port, module: module)));
      await tester.pumpAndSettle();
      final failed = module.outbox.enqueue(port.target, 'Failed row.');
      await tester.pumpAndSettle();
      expect(failed.state, DirectOutgoingState.failed);
      module.outbox.pause();
      final sending = module.outbox.enqueue(port.target, 'Sending row.');
      await tester.pumpAndSettle();
      expect(sending.state, DirectOutgoingState.sending);
      for (final message in [failed, sending]) {
        final row = find.byKey(ValueKey('outgoing-${message.id}'));
        final bubble = find.descendant(
          of: row,
          matching: find.byType(ChatMessageBubble),
        );
        expect(tester.widget<ChatMessageBubble>(bubble).continued, isTrue);
        expect(
          find.descendant(of: row, matching: find.byType(ChatAvatar)),
          findsNothing,
        );
      }
      expect(
        find.byKey(ValueKey('chat-send-pending-${sending.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('chat-send-retry-${failed.id}')),
        findsOneWidget,
      );
    } finally {
      await tester.pumpWidget(const SizedBox());
      module.dispose();
    }
  });

  testWidgets('room groups restart at unread, midnight, elapsed time, '
      'another speaker and system rows, and keep each sender skin', (
    tester,
  ) async {
    final port = _RoomFixture([_room(0, 0), _room(1, 1), _room(2, 2)]);
    final module = RoomChatModule(port, interval: const Duration(hours: 1))
      ..setRoom('example');
    try {
      const peerSkin = ChatBubbleSkin(
        ownFill: Colors.blue,
        ownBorder: Colors.blueAccent,
        otherFill: Colors.green,
        otherBorder: Colors.greenAccent,
        timeColor: Colors.white,
      );
      const ownSkin = ChatBubbleSkin(
        ownFill: Colors.indigo,
        ownBorder: Colors.indigoAccent,
        otherFill: Colors.orange,
        otherBorder: Colors.orangeAccent,
        timeColor: Colors.white,
      );
      final source = ChatBubbleSkinSource(
        lookup: (refs) async => {
          if (refs.contains(_peer)) _peer: (itemId: 'peer', version: 1),
          if (refs.contains(_self)) _self: (itemId: 'own', version: 1),
        },
        resolve: (id, _) => id == 'peer' ? peerSkin : ownSkin,
      );
      addTearDown(source.dispose);
      size(tester, const Size(1000, 1200));
      await tester.pumpWidget(
        app(
          ChatBubbleSkinSourceScope(
            source: source,
            selfRef: _self,
            child: RoomChatPanel(module: module),
          ),
        ),
      );
      await tester.pumpAndSettle();
      module.setFollowing(false);
      port.rows = [
        ...port.rows,
        _room(3, 3),
        _room(4, 4),
        _room(5, 10),
        _room(6, 11, kind: 'system'),
        _room(7, 12),
        _room(8, 13, own: true),
        _room(9, 14, own: true, omitRef: true),
      ];
      await module.refresh();
      await tester.pumpAndSettle();
      expect(module.firstUnreadSequence, 4);
      const expected = {
        0: false,
        1: true,
        2: true,
        3: false,
        4: false,
        5: false,
        7: false,
        8: false,
        9: true,
      };
      for (final entry in expected.entries) {
        final bubble = _expectRow(
          tester,
          'room-${entry.key}',
          continued: entry.value,
        );
        expect(bubble.skin, same(entry.key < 8 ? peerSkin : ownSkin));
      }
    } finally {
      await tester.pumpWidget(const SizedBox());
      module.dispose();
    }
  });

  testWidgets(
    'dark direct screenshot shows three messages then a new speaker',
    (tester) async {
      final port = _DirectFixture([
        _dm(0, 0),
        _dm(1, 1),
        _dm(2, 2),
        _dm(3, 3, incoming: false),
      ]);
      final boundary = await _showVisual(tester, _directPanel(port));
      _expectRow(tester, 'dm-1', continued: true);
      _expectRow(tester, 'dm-2', continued: true);
      _expectRow(tester, 'dm-3', continued: false, showsName: false);
      if (captureEnabled) {
        await _capture(tester, boundary, 'chat-group-dm-dark.png');
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('dark room screenshot shows three messages then a new speaker', (
    tester,
  ) async {
    final module = RoomChatModule(
      _RoomFixture([
        _room(0, 0),
        _room(1, 1),
        _room(2, 2),
        _room(3, 3, other: true),
      ]),
      interval: const Duration(hours: 1),
    )..setRoom('example');
    try {
      final boundary = await _showVisual(tester, RoomChatPanel(module: module));
      _expectRow(tester, 'room-1', continued: true);
      _expectRow(tester, 'room-2', continued: true);
      _expectRow(tester, 'room-3', continued: false);
      if (captureEnabled) {
        await _capture(tester, boundary, 'chat-group-room-dark.png');
      }
    } finally {
      await tester.pumpWidget(const SizedBox());
      module.dispose();
    }
  });
}

Future<Finder> _showVisual(WidgetTester tester, Widget child) async {
  size(tester, const Size(1000, 760));
  final key = GlobalKey();
  await tester.pumpWidget(RepaintBoundary(key: key, child: app(child)));
  await tester.pumpAndSettle();
  return find.byKey(key);
}

Future<void> _capture(WidgetTester tester, Finder finder, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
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

final class _DirectFixture implements DirectMessagesPort {
  _DirectFixture(this.rows, {int unread = 0})
    : target = Conversation(
        _peer,
        'Example Aster',
        '',
        _start,
        unread,
        'friend',
        conversationKey: 'a' * 64,
      );
  final List<DirectMessage> rows;
  final Conversation target;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<List<Conversation>> directory() async => [target];

  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => DirectPage(
    ref,
    rows.where((row) => row.sequence > after).toList(),
    after == 0 ? 1 : 0,
    rows.length,
    false,
    'friend',
  );

  @override
  void cancel() {}

  @override
  Future<void> close() async {}
}

final class _RoomFixture implements RoomChatPort {
  _RoomFixture(this.rows);
  List<RoomChatMessage> rows;

  @override
  bool get available => true;

  @override
  Future<RoomChatPage> read(
    String roomId, {
    int after = 0,
    int before = 0,
  }) async => RoomChatPage(
    rows.where((row) => row.sequence > after).toList(),
    rows.length,
    false,
  );

  @override
  Future<RoomChatMessage> send(String roomId, String text) async =>
      throw UnsupportedError('Read-only fixture');
}
