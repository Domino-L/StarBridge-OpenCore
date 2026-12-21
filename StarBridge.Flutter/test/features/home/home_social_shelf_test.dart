import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/chrome/presence_color.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_commands.dart';
import 'package:starbridge_flutter/features/party_rooms/room_invitations.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'home_test_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  testWidgets('shared game lines show server, ship and location in order', (
    tester,
  ) async {
    final home = _Home(tester)
      ..friends.rows = [
        _friend('a', '北辰', HomeFriendPresence.inGame, details: _allDetails),
        _friend('b', '阿木', HomeFriendPresence.online),
      ];
    await home.show();
    final server = find.text('同一服务器 · 欧服');
    final ship = find.text('飞船  Carrack');
    final location = find.text('位置  ArcCorp');
    final colors = tester.element(server).tokens.colors;
    expect(tester.widget<Text>(server).style?.color, colors.info);
    expect(tester.widget<Text>(server).style?.fontWeight, FontWeight.w700);
    for (final line in [server, ship, location]) {
      final text = tester.widget<Text>(line);
      expect(text.style?.fontSize, 12);
      expect(text.style?.height, 1.3);
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
    }
    for (final line in [ship, location]) {
      final text = tester.widget<Text>(line);
      expect(text.style?.color, colors.textSecondary);
      final span = text.textSpan! as TextSpan;
      expect(span.children!.single.style?.color, colors.textPrimary);
    }
    final action = homeKey('home-friend-action-a');
    final order = [
      homeKey('home-friend-presence-a'),
      server,
      ship,
      location,
      action,
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        tester.getTopLeft(order[i]).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(order[i - 1]).dy),
      );
    }
    // The in-game card's highlighted border is 1.5 instead of 1.
    expect(
      tester.getBottomLeft(action).dy,
      closeTo(tester.getBottomLeft(homeKey('home-friend-action-b')).dy, 0.5),
    );
    await home.close();
  });

  testWidgets('ship alone adds one line and leaves room for the button', (
    tester,
  ) async {
    final home = _Home(tester)
      ..friends.rows = [
        _friend(
          'a',
          '北辰',
          HomeFriendPresence.inGame,
          details: (
            server: null,
            sameServer: false,
            ship: 'Carrack',
            location: null,
          ),
        ),
      ];
    await home.show();
    final card = homeKey('home-shelf-card-friend-a');
    expect(tester.getSize(card), const Size(200, 200));
    expect(find.text('飞船  Carrack'), findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.byType(Text)),
      findsNWidgets(4),
    );
    expect(tester.takeException(), isNull);
    await home.close();
  });

  testWidgets('unshared and online friends keep the 140-high card', (
    tester,
  ) async {
    final home = _Home(tester)
      ..friends.rows = [
        _friend('a', '北辰', HomeFriendPresence.inGame),
        _friend('b', '阿木', HomeFriendPresence.online),
      ];
    await home.show();
    for (final id in ['a', 'b']) {
      final card = homeKey('home-shelf-card-friend-$id');
      expect(tester.getSize(card), const Size(200, 140));
      expect(
        find.descendant(of: card, matching: find.byType(Text)),
        findsNWidgets(3),
      );
    }
    await home.close();
  });

  testWidgets(
    '200-wide game card keeps the full name and ellipsizes location',
    (tester) async {
      const location = 'ArcCorp 141 号采矿区（莱瑞亚）';
      final home = _Home(tester)
        ..friends.rows = [
          _friend(
            'a',
            'Commander_Aurora_Nightfall',
            HomeFriendPresence.inGame,
            details: (
              server: '不同服务器 · 美服',
              sameServer: false,
              ship: 'Anvil Carrack Expedition',
              location: location,
            ),
          ),
        ];
      await home.show();
      final card = homeKey('home-shelf-card-friend-a');
      expect(tester.getSize(card), const Size(200, 200));
      final server = tester.widget<Text>(find.text('不同服务器 · 美服'));
      final colors = tester.element(card).tokens.colors;
      expect(server.style?.color, colors.textSecondary);
      expect(server.style?.fontWeight, FontWeight.w400);
      final name = tester.renderObject<RenderParagraph>(
        homeKey('home-friend-name-a'),
      );
      final at = tester.renderObject<RenderParagraph>(
        find.text('位置  $location'),
      );
      expect(name.didExceedMaxLines, isFalse);
      expect(at.didExceedMaxLines, isTrue);
      expect(tester.takeException(), isNull);
      await home.close();
    },
  );

  testWidgets('compact game card fits three lines above the action', (
    tester,
  ) async {
    final home = _Home(tester)
      ..friends.rows = [
        _friend('a', '北辰', HomeFriendPresence.inGame, details: _allDetails),
      ];
    tester.view.physicalSize = const Size(1200, 1800);
    await home.show();
    final card = homeKey('home-shelf-card-friend-a');
    expect(tester.getSize(card), const Size(170, 170));
    final button = tester.getRect(homeKey('home-friend-action-a'));
    final bottom = tester.getBottomLeft(find.text('位置  ArcCorp')).dy;
    expect(button.top, greaterThanOrEqualTo(bottom));
    expect(button.bottom, lessThanOrEqualTo(tester.getBottomLeft(card).dy));
    expect(tester.takeException(), isNull);
    await home.close();
  });

  testWidgets('long friend names fit two lines on 200-wide cards', (
    tester,
  ) async {
    const names = ['Commander_Aurora_Nightfall', '星海拾荒者·北落师门号'];
    final home = _Home(tester)
      ..friends.rows = [
        for (final (i, name) in names.indexed)
          _friend('$i', name, HomeFriendPresence.online),
      ];
    await home.show();
    for (final (i, name) in names.indexed) {
      final card = homeKey('home-shelf-card-friend-$i');
      expect(tester.getSize(card), const Size(200, 140));
      final label = homeKey('home-friend-name-$i');
      final text = tester.widget<Text>(label);
      expect(text.data, name);
      expect(text.maxLines, 2);
      final paragraph = tester.renderObject<RenderParagraph>(label);
      expect(paragraph.didExceedMaxLines, isFalse, reason: name);
      expect(
        tester.getRect(card).contains(tester.getBottomRight(label)),
        isTrue,
      );
    }
    expect(tester.takeException(), isNull);
    await home.close();
  });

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

  testWidgets(
    'Social starts with the daily sign, then in-game and other friends',
    (tester) async {
      final home = _Home(tester)
        ..friends.rows = [
          _friend('a', '阿木', HomeFriendPresence.online),
          _friend('b', '北辰', HomeFriendPresence.inGame),
          _friend('c', '长庚', HomeFriendPresence.away),
        ]
        ..port.rooms = [_room('r1', '派罗车队'), _room('full', '满了', members: 2)];
      final sign = ValueNotifier<HomeDailySign?>((
        card: HomeShelfCard(id: 'test-sign', builder: (_) => const Text('今日签')),
        drawn: false,
      ));
      addTearDown(sign.dispose);
      await home.show(dailySign: sign);

      final social = homeKey('home-shelf-social');
      final order = ['test-sign', 'friend-b', 'friend-a', 'friend-c'];
      expect(
        find.descendant(
          of: social,
          matching: homeKey('home-shelf-card-test-sign'),
        ),
        findsOneWidget,
      );
      for (var i = 1; i < order.length; i++) {
        expect(
          tester.getTopLeft(homeKey('home-shelf-card-${order[i]}')).dx,
          greaterThan(
            tester.getTopLeft(homeKey('home-shelf-card-${order[i - 1]}')).dx,
          ),
        );
      }
      expect(homeKey('home-shelf-card-room-full'), findsNothing);
      expect(homeKey('home-shelf-card-room-r1'), findsNothing);
      // The sign keeps its 动态 size (D926): 420 wide, 300 high before the
      // draw; friends beside it narrow to 168 (D936).
      expect(
        tester.getSize(homeKey('home-shelf-card-friend-b')),
        const Size(168, 300),
      );
      expect(
        tester.getSize(homeKey('home-shelf-card-test-sign')),
        const Size(420, 300),
      );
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
      expect(find.textContaining('3 位好友在线'), findsOneWidget);
      expect(find.textContaining('房间在招人'), findsNothing);

      await tester.tap(homeKey('home-friend-action-a'));
      expect(home.messaged, ['a']);
      await tester.tap(
        find.descendant(of: social, matching: find.text('全部 ›')),
      );
      expect(home.route, '/friends');
      await home.close();
    },
  );

  testWidgets('beside the sign a friend is a name card: handle under the '
      'name, a grey button with the reason, the sign slip only when shared '
      '(D931, D935, D936)', (tester) async {
    final home = _Home(tester);
    home.friends.silent.add('b');
    home.friends.rows = [
      _friend(
        'a',
        '阿木',
        HomeFriendPresence.online,
        gameId: 'Amu_Star',
        sign: (fortune: '小吉', rarity: 'copper', rarityName: '铜签'),
      ),
      _friend('b', 'Domino', HomeFriendPresence.online, gameId: 'Domino'),
      _friend(
        'c',
        '北辰',
        HomeFriendPresence.inGame,
        details: _allDetails,
        gameId: 'Beichen_07',
      ),
    ];
    final sign = ValueNotifier<HomeDailySign?>((
      card: HomeShelfCard(id: 'test-sign', builder: (_) => const Text('今日签')),
      drawn: true,
    ));
    addTearDown(sign.dispose);
    await home.show(dailySign: sign);

    expect(
      tester.getSize(homeKey('home-shelf-card-test-sign')),
      const Size(420, 252),
    );
    expect(
      tester.getSize(homeKey('home-shelf-card-friend-a')),
      const Size(168, 252),
    );
    // Name, then the handle right under it, both right of the avatar.
    final name = tester.getRect(homeKey('home-friend-name-a'));
    final handle = tester.getRect(homeKey('home-friend-game-id-a'));
    expect(
      tester.widget<Text>(homeKey('home-friend-game-id-a')).data,
      'Amu_Star',
    );
    expect(handle.left, name.left);
    expect(handle.top, greaterThanOrEqualTo(name.bottom));
    expect(
      tester.getRect(homeKey('home-friend-presence-a')).top,
      greaterThanOrEqualTo(handle.bottom),
    );
    // A handle equal to the name is not repeated.
    expect(homeKey('home-friend-game-id-b'), findsNothing);
    expect(homeKey('home-friend-game-id-c'), findsOneWidget);

    // The sign slip sits bottom right, on the button's row; none unshared.
    final slip = tester.getRect(homeKey('home-friend-sign-a'));
    final button = tester.getRect(homeKey('home-friend-action-a'));
    final card = tester.getRect(homeKey('home-shelf-card-friend-a'));
    expect(slip.left, greaterThan(button.right));
    expect(slip.bottom, closeTo(button.bottom, 1));
    expect(card.right - slip.right, lessThan(20));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is StarBridgeTooltip && widget.message == '今日签 小吉 · 铜签',
      ),
      findsOneWidget,
    );
    expect(homeKey('home-friend-sign-b'), findsNothing);
    expect(homeKey('home-friend-sign-c'), findsNothing);

    // No chat target: the button stays, grey, with the reason.
    final silent = tester.widget<OutlinedButton>(
      homeKey('home-friend-action-b'),
    );
    expect(silent.onPressed, isNull);
    expect(
      find.descendant(
        of: homeKey('home-friend-action-b'),
        matching: find.text('私信未迁移'),
      ),
      findsOneWidget,
    );
    await tester.tap(homeKey('home-friend-action-a'));
    expect(home.messaged, ['a']);
    await home.close();
  });

  testWidgets('a name card is one Tab stop with a blue focus ring; the avatar '
      'and name open the avatar menu, as a right-click does, and the card '
      'itself opens the chat (D945)', (tester) async {
    final home = _Home(tester);
    home.friends
      ..menus = true
      ..silent.add('b');
    home.friends.rows = [
      _friend('a', '阿木', HomeFriendPresence.online, gameId: 'Amu_Star'),
      _friend('b', 'Domino', HomeFriendPresence.online),
      _friend('c', '长庚', HomeFriendPresence.away),
    ];
    final sign = ValueNotifier<HomeDailySign?>((
      card: HomeShelfCard(id: 'test-sign', builder: (_) => const Text('今日签')),
      drawn: true,
    ));
    addTearDown(sign.dispose);
    await home.show(dailySign: sign);

    // Tab order: each card stops once, left to right; the messageable cards
    // on the card, the one without a chat target on its avatar menu. The
    // buttons are not extra stops.
    final stops = <String>[];
    for (var i = 0; i < 60 && stops.length < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focus = FocusManager.instance.primaryFocus!.rect;
      for (final id in ['a', 'b', 'c']) {
        final card = tester.getRect(homeKey('home-shelf-card-friend-$id'));
        if (card.contains(focus.center)) {
          expect(stops, isNot(contains(id)), reason: 'one stop per card');
          stops.add(id);
          if (id != 'b') {
            // The card itself, not the button, and its ring is visible on
            // the card's own edge in the focus colour.
            expect(focus, tester.getRect(homeKey('home-friend-card-$id')));
            final ring = tester.widget<DecoratedBox>(
              homeKey('home-friend-focus-$id'),
            );
            final border = (ring.decoration as BoxDecoration).border! as Border;
            final context = tester.element(homeKey('home-friend-focus-$id'));
            expect(border.top.color, context.tokens.colors.focusRing);
            expect(border.top.width, context.tokens.stroke.focusWidth);
            expect(
              tester.getRect(homeKey('home-friend-focus-$id')),
              tester.getRect(homeKey('home-friend-card-$id')),
            );
            final shelf = tester.getRect(homeKey('home-shelf-card-friend-$id'));
            expect(focus.width, closeTo(shelf.width, 2));
            expect(focus.height, closeTo(shelf.height, 2));
          } else {
            expect(
              focus,
              tester.getRect(
                find.descendant(
                  of: homeKey('home-shelf-card-friend-b'),
                  matching: find.byKey(const Key('user-avatar-menu-anchor')),
                ),
              ),
            );
            // The ring still frames the whole card.
            final ring = tester.widget<DecoratedBox>(
              homeKey('home-friend-focus-b'),
            );
            expect((ring.decoration as BoxDecoration).border, isNotNull);
          }
        }
      }
    }
    expect(stops, ['a', 'b', 'c']);
    // Only the focused card shows the ring.
    final unfocused = tester.widget<DecoratedBox>(
      homeKey('home-friend-focus-a'),
    );
    expect((unfocused.decoration as BoxDecoration).border, isNull);

    // Enter on a focused card opens the chat.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    while (!tester
        .getRect(homeKey('home-friend-card-a'))
        .contains(
          FocusManager.instance.primaryFocus?.rect.center ?? Offset.zero,
        )) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(home.messaged, ['a']);

    // The avatar or name opens the avatar menu and not the chat.
    final menuOf = find.descendant(
      of: homeKey('home-shelf-card-friend-a'),
      matching: find.byKey(const Key('user-avatar-menu-anchor')),
    );
    expect(menuOf, findsOneWidget);
    await tester.tap(homeKey('home-friend-name-a'));
    await tester.pumpAndSettle();
    expect(find.text('Amu_Star'), findsWidgets);
    expect(_menuOpen(tester, 'a'), isTrue);
    expect(home.messaged, ['a']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_menuOpen(tester, 'a'), isFalse);

    // A right-click anywhere on the card opens the same menu.
    await tester.tapAt(
      tester.getCenter(homeKey('home-shelf-card-friend-a')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(_menuOpen(tester, 'a'), isTrue);
    expect(home.messaged, ['a']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // A click on the rest of the card opens the chat.
    await tester.tapAt(tester.getCenter(homeKey('home-shelf-card-friend-a')));
    await tester.pumpAndSettle();
    expect(home.messaged, ['a', 'a']);
    expect(_menuOpen(tester, 'a'), isFalse);

    // Without a chat target: the card does nothing, the grey button explains.
    await tester.tapAt(tester.getCenter(homeKey('home-shelf-card-friend-b')));
    await tester.pumpAndSettle();
    expect(home.messaged, ['a', 'a']);
    expect(_menuOpen(tester, 'b'), isFalse);
    // Its empty space still takes the right-click.
    await tester.tapAt(
      tester.getCenter(homeKey('home-shelf-card-friend-b')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(_menuOpen(tester, 'b'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is StarBridgeTooltip && w.message.startsWith('私信需要星桥中继账号'),
      ),
      findsOneWidget,
    );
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

  testWidgets('a current room adds no social card or title detail', (
    tester,
  ) async {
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
      findsNothing,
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

const HomeFriendDetails _allDetails = (
  server: '同一服务器 · 欧服',
  sameServer: true,
  ship: 'Carrack',
  location: 'ArcCorp',
);

HomeFriend _friend(
  String id,
  String name,
  HomeFriendPresence presence, {
  HomeFriendDetails? details,
  String? gameId,
  HomeFriendSign? sign,
}) => (
  id: id,
  name: name,
  presence: presence,
  details: details == null ? null : (_) => details,
  avatar: (_, size) => SizedBox.square(dimension: size),
  message: null,
  gameId: gameId,
  sign: sign,
  identity: null,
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
  // Friends without a chat target (私信未迁移).
  final Set<String> silent = {};
  // Wrap the avatar and name in the app's avatar menu (D945).
  bool menus = false;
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
              details: friend.details,
              avatar: friend.avatar,
              message: silent.contains(friend.id)
                  ? null
                  : (BuildContext _) => messaged.add(friend.id),
              gameId: friend.gameId,
              sign: friend.sign,
              identity: menus
                  ? (_, child, requests) => UserAvatarMenu(
                      name: friend.name,
                      target: UserTarget('friend', 'ref-${friend.id}'),
                      openRequests: requests,
                      child: child,
                    )
                  : null,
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

  Future<void> show({ValueNotifier<HomeDailySign?>? dailySign}) async {
    await tester.pumpWidget(
      homeTestApp(
        HomePage(
          chrome: chrome,
          rooms: rooms,
          liveData: data,
          dailySign: dailySign,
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

bool _menuOpen(WidgetTester tester, String id) => tester
    .widget<RawMenuAnchor>(
      find.descendant(
        of: homeKey('home-shelf-card-friend-$id'),
        matching: find.byType(RawMenuAnchor),
      ),
    )
    .controller
    .isOpen;
