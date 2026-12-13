// D203 (user: 全按建议; own avatar shown; organization and main fleet chat):
// consecutive messages group, bubbles carry the text, the time is light in
// the bubble corner, days are a small pill, and the bubble look comes from
// one ChatBubbleSkin that a scope can replace.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/organization_holo.dart';
import 'package:starbridge_flutter/features/communities/community_chat_features.dart';
import 'package:starbridge_flutter/features/communities/community_chat_holo_parts.dart';
import 'package:starbridge_flutter/features/communities/community_chat_list_item.dart';
import 'package:starbridge_flutter/features/communities/community_chat_message_tile.dart';
import 'package:starbridge_flutter/features/communities/community_chat_panel.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;
import 'community_chat_mentions_test.dart' show FeaturedChat;

String _r(int i) => i.toRadixString(16).padLeft(32, '0');
const _a = 'b0000000000000000000000000000001';
const _b = 'b0000000000000000000000000000002';
const _me = 'b0000000000000000000000000000003';

Map<String, Object?> _row(
  int seq,
  String sender,
  String at, {
  bool self = false,
  String text = 'text',
}) => {
  'sequence': seq,
  'messageRef': _r(seq),
  'senderRef': sender,
  'senderCallsign': self ? 'Me' : 'Pilot $sender'.substring(0, 7),
  'senderGameId': '',
  'senderRoleTitle': '成员',
  'senderRoleColor': '#29AFFF',
  'text': '$text $seq',
  'createdAt': at,
  'isSelf': self,
  'hasAvatar': false,
  'hasAttachment': false,
};

CommunityChatMessage _m(
  int seq,
  String sender,
  String at, {
  bool self = false,
}) => CommunityChatMessage.parse(_row(seq, sender, at, self: self));

CommunityChatPage _page(List<Map<String, Object?>> rows) =>
    CommunityChatPage.parse({
      'schemaVersion': 1,
      'targetRef': 'a' * 32,
      'unreadCount': 0,
      'latestSequence': rows.length,
      'oldestSequence': 1,
      'canSend': true,
      'hasOlder': false,
      'serverTime': '2026-11-24T12:00:00Z',
      'messages': rows,
    });

Future<FeaturedChat> _panel(
  WidgetTester tester,
  List<Map<String, Object?>> rows, {
  ChatBubbleSkin? skin,
}) async {
  await loadFonts();
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final port = FeaturedChat(const CommunityChatFeatures(replies: true))
    ..next = _page(rows);
  addTearDown(port.changes.close);
  Widget panel = CommunityChatPanel(
    port: port,
    targetRef: 'a' * 32,
    name: 'Org',
    onBack: () {},
  );
  if (skin != null) panel = ChatBubbleSkinScope(skin: skin, child: panel);
  await tester.pumpWidget(app(OrganizationHolo(child: panel)));
  await tester.pumpAndSettle();
  return port;
}

Map<int, bool> _continued(WidgetTester tester) => {
  for (final tile in tester.widgetList<CommunityChatMessageTile>(
    find.byType(CommunityChatMessageTile),
  ))
    tile.message.sequence: tile.continued,
};

void main() {
  group('group rule', () {
    final first = _m(1, _a, '2026-11-24T10:00:00Z');
    test('same sender within five minutes continues', () {
      expect(
        communityChatContinues(
          first,
          _m(2, _a, '2026-11-24T10:04:59Z'),
          breakBefore: false,
        ),
        isTrue,
      );
    });
    test('five minutes or more, another sender, own vs other or a break '
        'starts a new group', () {
      expect(
        communityChatContinues(
          first,
          _m(2, _a, '2026-11-24T10:05:00Z'),
          breakBefore: false,
        ),
        isFalse,
      );
      expect(
        communityChatContinues(
          first,
          _m(2, _b, '2026-11-24T10:01:00Z'),
          breakBefore: false,
        ),
        isFalse,
      );
      expect(
        communityChatContinues(
          first,
          _m(2, _a, '2026-11-24T10:01:00Z', self: true),
          breakBefore: false,
        ),
        isFalse,
      );
      expect(
        communityChatContinues(
          first,
          _m(2, _a, '2026-11-24T10:01:00Z'),
          breakBefore: true,
        ),
        isFalse,
      );
      expect(
        communityChatContinues(
          null,
          _m(2, _a, '2026-11-24T10:01:00Z'),
          breakBefore: false,
        ),
        isFalse,
      );
    });
  });

  testWidgets('the panel groups consecutive messages and a new day breaks '
      'the group', (tester) async {
    await _panel(tester, [
      _row(1, _a, '2026-11-23T23:58:00Z'),
      _row(2, _a, '2026-11-24T10:00:00Z'),
      _row(3, _a, '2026-11-24T10:01:00Z'),
      _row(4, _b, '2026-11-24T10:02:00Z'),
      _row(5, _me, '2026-11-24T10:03:00Z', self: true),
      _row(6, _me, '2026-11-24T10:03:30Z', self: true),
    ]);
    expect(_continued(tester), {
      1: false,
      2: false, // a new day
      3: true,
      4: false,
      5: false,
      6: true,
    });
    expect(find.byType(CommunityChatDayBreak), findsNWidgets(2));
  });

  testWidgets('own messages: bubble on the right with your avatar, no name '
      'line; others: name once per group', (tester) async {
    await _panel(tester, [
      _row(1, _a, '2026-11-24T10:00:00Z'),
      _row(2, _a, '2026-11-24T10:00:30Z'),
      _row(3, _me, '2026-11-24T10:01:00Z', self: true),
    ]);
    expect(find.text('Pilot b'), findsOneWidget, reason: 'Name once.');
    expect(find.text('Me'), findsNothing, reason: 'No name for yourself.');
    final own = tester.getRect(find.text('text 3'));
    final other = tester.getRect(find.text('text 1'));
    expect(own.left, greaterThan(other.right));
  });

  testWidgets('the bubble look comes from the skin scope', (tester) async {
    const skin = ChatBubbleSkin(
      ownFill: Color(0xff112233),
      ownBorder: Color(0xff445566),
      otherFill: Color(0xff778899),
      otherBorder: Color(0xffaabbcc),
      timeColor: Color(0xffddeeff),
    );
    await _panel(tester, [
      _row(1, _a, '2026-11-24T10:00:00Z'),
      _row(2, _me, '2026-11-24T10:01:00Z', self: true),
    ], skin: skin);
    final fills = {
      for (final box in tester.widgetList<Container>(find.byType(Container)))
        if (box.decoration case BoxDecoration(:final color?)) color,
    };
    expect(fills, containsAll([skin.ownFill, skin.otherFill]));
  });
}
