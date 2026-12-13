import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/chrome/presence_color.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_commands.dart';
import 'package:starbridge_flutter/features/party_rooms/room_invitations.dart';

import 'home_test_fixture.dart';

/// H4: friends in the game first, recruiting rooms between, other friends
/// after; "你在房间里" while in a room; one line when nobody is on line.
void main() {
  testWidgets('friend status dots use the shared presence colors', (
    tester,
  ) async {
    final home = _Home(tester)
      ..friends.rows = [
        _friend('game', 'Domino', HomeFriendPresence.inGame),
        _friend('online', '阿木', HomeFriendPresence.online),
        _friend('away', '长庚', HomeFriendPresence.away),
      ];
    await home.show();

    for (final (id, presenceKey) in [
      ('game', 'presence.inGame'),
      ('online', 'presence.online'),
      ('away', 'presence.away'),
    ]) {
      final label = homeKey('home-friend-presence-$id');
      final colors = tester.element(label).tokens.colors;
      final statusRow = find
          .ancestor(of: label, matching: find.byType(Row))
          .first;
      final dot = tester.widget<DecoratedBox>(
        find.descendant(of: statusRow, matching: find.byType(DecoratedBox)),
      );
      final color = (dot.decoration as BoxDecoration).color;
      expect(color, presenceColor(colors, presenceKey), reason: presenceKey);
      if (id == 'away') {
        expect(color, isNot(colors.textSecondary));
      }
    }
    await home.close();
  });

  testWidgets('order: in game, recruiting rooms, then online and away', (
    tester,
  ) async {
    final home = _Home(tester)
      ..friends.rows = [
        _friend('a', '阿木', HomeFriendPresence.online),
        _friend('b', '北辰', HomeFriendPresence.inGame),
        _friend('c', '长庚', HomeFriendPresence.away),
      ]
      ..port.rooms = [_room('r1', '派罗车队'), _room('full', '满了', members: 2)];
    await home.show();

    expect(homeKey('home-shelf-social'), findsOneWidget);
    final order = ['friend-b', 'room-r1', 'friend-a', 'friend-c'];
    for (var i = 1; i < order.length; i++) {
      expect(
        tester.getTopLeft(homeKey('home-shelf-card-${order[i]}')).dx,
        greaterThan(
          tester.getTopLeft(homeKey('home-shelf-card-${order[i - 1]}')).dx,
        ),
      );
    }
    expect(homeKey('home-shelf-card-room-full'), findsNothing);
    expect(tester.getSize(homeKey('home-shelf-card-friend-b')).width, 200);
    expect(tester.getSize(homeKey('home-shelf-card-room-r1')).width, 300);
    expect(
      find.descendant(
        of: homeKey('home-shelf-card-friend-b'),
        matching: homeKey('home-shelf-highlight'),
      ),
      findsOneWidget,
    );
    // A friend on line (not sharing a game) has no blue edge and reads 在线.
    expect(
      find.descendant(
        of: homeKey('home-shelf-card-friend-a'),
        matching: homeKey('home-shelf-highlight'),
      ),
      findsNothing,
    );
    expect(tester.widget<Text>(homeKey('home-friend-presence-a')).data, '在线');
    expect(find.text('1 人在游戏中'), findsOneWidget);
    expect(find.textContaining('3 位好友在线 · 1 个房间在招人'), findsOneWidget);

    await tester.tap(homeKey('home-friend-action-a'));
    expect(home.messaged, ['a']);
    await tester.tap(homeKey('home-shelf-card-room-r1'));
    expect(home.route, '/rooms');
    expect(home.rooms.selectedRoomId, 'r1');
    await home.close();
  });

  testWidgets('the friend button invites only while you host a room and may '
      'invite (D145 甲); otherwise it messages', (tester) async {
    final host = _Home(tester)
      ..friends.rows = [_friend('a', '阿木', HomeFriendPresence.online)]
      ..port.rooms = [_room('mine', '我的房间', current: true)];
    await host.show();
    expect(
      find.descendant(
        of: homeKey('home-friend-action-a'),
        matching: find.text('邀请进房间'),
      ),
      findsOneWidget,
    );
    await host.close();

    final cannot = _Home(tester)
      ..friends.rows = [_friend('a', '阿木', HomeFriendPresence.online)]
      ..port.invitations = false
      ..port.rooms = [_room('mine', '我的房间', current: true)];
    await cannot.show();
    expect(
      find.descendant(
        of: homeKey('home-friend-action-a'),
        matching: find.text('发消息'),
      ),
      findsOneWidget,
    );
    await cannot.close();

    final outside = _Home(tester)
      ..friends.rows = [_friend('a', '阿木', HomeFriendPresence.online)];
    await outside.show();
    expect(
      find.descendant(
        of: homeKey('home-friend-action-a'),
        matching: find.text('发消息'),
      ),
      findsOneWidget,
    );
    await outside.close();
  });

  testWidgets('a legacy account (no SCM sign-in) still gets the row and one '
      'friends read', (tester) async {
    final home = _Home(tester)
      ..kind.value = HomeAccountKind.legacy
      ..friends.rows = [_friend('a', '阿木', HomeFriendPresence.online)];
    await home.show();
    expect(homeKey('home-shelf-social'), findsOneWidget);
    expect(home.friends.reads, 1);
    await home.close();
  });

  testWidgets('in a room: only friends, the title says so', (tester) async {
    final home = _Home(tester)
      ..friends.rows = [_friend('a', '阿木', HomeFriendPresence.online)]
      ..port.rooms = [_room('mine', '我的房间', current: true)];
    await home.show();
    expect(homeKey('home-shelf-card-room-mine'), findsNothing);
    expect(
      find.descendant(
        of: homeKey('home-shelf-social'),
        matching: find.textContaining('你在房间里'),
      ),
      findsOneWidget,
    );
    await home.close();
  });

  testWidgets('nobody on line collapses to one line; local mode and an '
      'unread friends list leave the row out', (tester) async {
    final home = _Home(tester)..friends.rows = [];
    await home.show();
    expect(homeKey('home-shelf-empty-social'), findsOneWidget);
    expect(find.text('好友都不在线'), findsOneWidget);
    await home.close();

    final local = _Home(tester)
      ..kind.value = HomeAccountKind.local
      ..friends.rows = [_friend('a', '阿木', HomeFriendPresence.online)];
    await local.show();
    expect(homeKey('home-shelf-social'), findsNothing);
    expect(local.friends.reads, 0);
    await local.close();

    final unread = _Home(tester);
    await unread.show();
    expect(homeKey('home-shelf-social'), findsNothing);
    expect(unread.friends.reads, 1);
    await unread.close();
  });
}

HomeFriend _friend(String id, String name, HomeFriendPresence presence) => (
  id: id,
  name: name,
  presence: presence,
  avatar: (_, size) => SizedBox.square(dimension: size),
  message: null,
);

PartyRoom _room(
  String id,
  String title, {
  int members = 1,
  bool current = false,
}) => PartyRoom(
  id: id,
  title: title,
  goal: '',
  capacity: 2,
  isPublic: true,
  eligibility: '',
  admissionMode: '',
  passwordRequired: false,
  voice: '',
  language: '',
  expiresAt: DateTime.utc(2100),
  recruitmentClosesAt: null,
  viewerIsHost: current,
  members: [
    for (var i = 0; i < members; i++)
      RoomMember(
        callsign: '成员$i',
        gameId: '',
        isHost: i == 0,
        presence: '',
        location: '',
        ship: '',
        shard: '',
        isSelf: current && i == 0,
      ),
  ],
);

final class _Friends extends ChangeNotifier implements HomeFriends {
  List<HomeFriend>? _rows;
  int reads = 0;
  final List<String> messaged;
  _Friends(this.messaged);

  @override
  List<HomeFriend>? get rows => _rows;
  set rows(List<HomeFriend>? value) => _rows = value == null
      ? null
      : [
          for (final friend in value)
            (
              id: friend.id,
              name: friend.name,
              presence: friend.presence,
              avatar: friend.avatar,
              message: (BuildContext _) => messaged.add(friend.id),
            ),
        ];

  @override
  Future<void> refresh() async => reads++;
}

class _RoomsPort extends TestHomeRooms
    implements RoomInvitationsPort, RoomManagementPort {
  List<PartyRoom> rooms = const [];
  bool invitations = true;
  @override
  bool get supportsInvitations => invitations;
  @override
  bool get supportsManagement => true;
  @override
  Future<RoomReadResult> read() async {
    reads++;
    final current = rooms.where((room) => room.viewerIsHost).firstOrNull;
    return RoomReadResult(
      RoomReadState.ready,
      directory: RoomDirectory(
        rooms: rooms,
        currentRoomId: current?.id,
        serverTime: DateTime.utc(2026),
      ),
    );
  }
}

class _Home {
  _Home(this.tester) {
    setHomeTestSize(tester, const Size(1500, 1800));
    friends = _Friends(messaged);
    rooms = PartyRoomsModule(port);
    data = HomeLiveData(
      accountKind: () => kind.value,
      accountChanges: kind,
      friends: friends,
    );
    addTearDown(() {
      kind.dispose();
      friends.dispose();
      rooms.dispose();
    });
  }

  final WidgetTester tester;
  final kind = ValueNotifier(HomeAccountKind.scm);
  final messaged = <String>[];
  late final _Friends friends;
  final port = _RoomsPort();
  final chrome = InMemoryShellChrome();
  late final PartyRoomsModule rooms;
  late final HomeLiveData data;
  String? route;

  Future<void> show() async {
    await tester.pumpWidget(
      homeTestApp(
        HomePage(
          chrome: chrome,
          rooms: rooms,
          liveData: data,
          scene: const ColoredBox(color: Colors.black),
        ),
        onOpen: (value) => route = value,
      ),
    );
    await tester.pump();
    final position = homeScroll(
      tester,
      'home-page-scroll',
      Axis.vertical,
    ).position;
    // The first screen fills the window; show every shelf at once.
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    await tester.pump();
  }

  Future<void> close() async => tester.pumpWidget(const SizedBox.shrink());
}
