import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_backdrop_text.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friend_details.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/app/shell/chrome/presence_color.dart';

import '../../features/friends/social_layout_test.dart'
    show app, size, capture, loadFonts;
import 'menu_friend_commands_test.dart' show CommandPort, directory, answer;

const roster = MenuFriendsView(
  'ready',
  interactive: true,
  incoming: 1,
  identity: (name: '远航者', handle: 'Pathfinder', avatar: null),
  self: (
    key: 'self1',
    status: 'presence.online',
    change: true,
    busy: false,
    failed: false,
  ),
  rows: [
    (name: '北辰', presence: 'inGame', key: 'f1', avatar: null),
    (name: '白鸦', presence: 'online', key: 'f2', avatar: null),
    (name: '回声', presence: 'away', key: 'f3', avatar: null),
    (name: '长夜', presence: 'offline', key: 'f4', avatar: null),
    (name: '无共享状态', presence: 'unknown', key: 'f5', avatar: null),
  ],
  requests: [(name: '新朋友', presence: 'unknown', key: 'f6', avatar: null)],
  actions: {
    'f6': ['accept', 'reject'],
    'f1': ['remove', 'block'],
  },
  chatKeys: {'f1', 'f2', 'f3', 'f4'},
);

void main() {
  setUpAll(loadFonts);
  testWidgets('BUILD128 friends count distinguishes a failed read from zero', (
    tester,
  ) async {
    Future<void> render(String state) async {
      await tester.pumpWidget(
        app(
          MenuFriendsPanel(
            view: MenuFriendsView(state, interactive: true),
            onClose: () {},
            onAction: (_, _, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await render('unavailable');
    expect(find.text('好友 · —'), findsOneWidget);
    expect(find.text('暂时无法读取好友，将自动重试。'), findsOneWidget);
    await render('ready');
    expect(find.text('好友 · 0'), findsOneWidget);
  });
  testWidgets(
    'game details share the presence line and wrap in narrow windows',
    (tester) async {
      for (final width in [500.0, 220.0]) {
        await tester.pumpWidget(
          app(
            Center(
              child: SizedBox(
                width: width,
                child: MenuFriendsPanel(
                  onClose: () {},
                  embedded: true,
                  view: const MenuFriendsView(
                    'ready',
                    rows: [
                      (
                        name: 'Fixture',
                        presence: 'inGame',
                        key: 'game',
                        avatar: null,
                      ),
                    ],
                    details: {
                      'game': MenuFriendDetails({
                        'serverId': 'Server',
                        'location': 'Place',
                      }, {}),
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (width == 500) {
          expect(
            tester.getTopLeft(find.text('Server')).dy,
            tester.getTopLeft(find.text('游戏中')).dy,
          );
          expect(
            tester.getTopLeft(find.text('Server')).dx,
            greaterThan(tester.getTopLeft(find.text('游戏中')).dx),
          );
        }
        expect(find.text('Place'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
  test(
    'menu presence reuses client status tokens rather than decorative cyan',
    () {
      final colors = FutureRestraintStyle.resolve(AppearanceMode.dark).colors;
      for (final state in ['online', 'inGame', 'away', 'offline']) {
        expect(
          menuPresenceColor(state),
          presenceColor(colors, 'presence.$state'),
        );
      }
      expect(menuPresenceColor('online'), const Color(0xff53b7ff));
      expect(menuPresenceColor('online'), isNot(BridgeInk.blue));
      expect(menuPresenceColor('invisible'), colors.offline);
      expect(menuPresenceColor('unknown'), BridgeInk.muted);
    },
  );
  testWidgets(
    'account scope changes clear local search without clearing ordinary refresh drafts',
    (tester) async {
      Future<void> subject(String scope) => tester.pumpWidget(
        app(
          SizedBox(
            width: 340,
            child: MenuFriendsPanel(
              embedded: true,
              onClose: () {},
              onAction: (_, _, _) {},
              view: MenuFriendsView(
                'ready',
                interactive: true,
                scope: scope,
                rows: roster.rows,
              ),
            ),
          ),
        ),
      );
      await subject('friends1');
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('friends-account-search')),
        'private draft',
      );
      await subject('friends1');
      await tester.pumpAndSettle();
      expect(find.text('private draft'), findsOneWidget);
      await subject('friends2');
      await tester.pumpAndSettle();
      expect(find.text('private draft'), findsNothing);
      expect(find.text('北辰'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'WPF roster order, direct request actions, single search and avatar menu',
    (tester) async {
      size(tester, const Size(900, 1000));
      final actions = <String>[], chats = <String>[], profiles = <String>[];
      final shot = GlobalKey();
      await tester.pumpWidget(
        app(
          Center(
            child: RepaintBoundary(
              key: shot,
              child: SizedBox(
                width: 340,
                height: 900,
                child: ColoredBox(
                  color: BridgeInk.window,
                  child: MenuFriendsPanel(
                    view: roster,
                    onClose: () {},
                    onChat: chats.add,
                    onProfile: profiles.add,
                    onAction: (a, k, v) => actions.add('$a/$k/$v'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      // Own header: second line is "@account".
      expect(find.text('@Pathfinder'), findsOneWidget);
      // D573: pending requests are listed at the top and answered in place.
      expect(find.text('新朋友'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('friend-inline-accept-f6')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('friends-requests'))).dy,
        lessThan(tester.getTopLeft(find.text('北辰')).dy),
      );
      expect(find.text('状态未共享 · 1'), findsNothing);
      expect(find.text('离线'), findsNWidgets(2));
      expect(roster.rows.last.presence, 'unknown');
      expect(find.text('在线 · 3'), findsOneWidget);
      expect(find.text('暂离'), findsOneWidget);
      expect(find.text('离线 · 2'), findsOneWidget);
      await capture(tester, shot, 'menu-friends-wpf-structure');
      await tester.tap(find.byKey(const ValueKey('friends-requests')));
      expect(actions, ['section//incoming']);
      await tester.tap(find.byKey(const ValueKey('friend-open-f1')));
      await tester.pumpAndSettle();
      expect(chats, isEmpty);
      expect(find.byKey(const ValueKey('friend-chat-f1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('friend-chat-f1')));
      await tester.pumpAndSettle();
      expect(chats, ['f1']);
      await tester.tap(find.byKey(const ValueKey('f1')));
      await tester.pumpAndSettle();
      expect(chats, ['f1']);
      expect(profiles, ['f1']);
      expect(find.text('查看个人页面'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('f1')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(profiles, ['f1']);
      expect(find.text('查看个人页面'), findsOneWidget);
      expect(find.byKey(const ValueKey('friend-remove-f1')), findsOneWidget);
      await tester.tap(find.text('查看个人页面'));
      await tester.pumpAndSettle();
      expect(profiles, ['f1', 'f1']);
      await tester.tap(
        find.byKey(const ValueKey('f1')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('friends-account-search')),
        '北辰',
      );
      await tester.pumpAndSettle();
      expect(find.text('白鸦'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      expect(actions.last, 'search//北辰');
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets('short friend window remains scrollable at text scale $scale', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SizedBox(
              width: 300,
              height: 132,
              child: MenuFriendsPanel(
                view: roster,
                embedded: true,
                onClose: () {},
                onAction: (_, _, _) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('friend-row-f4')));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'requests use opaque validated targets alongside roster, preserved controls on loading',
    (tester) async {
      final port = CommandPort(), views = <Map<String, Object?>>[];
      final session = MenuFriendsSession(
        port,
        views.add,
        identity: () => (
          name: 'Me',
          handle: 'fixture',
          avatar: 'https://not-forwarded.invalid/image',
        ),
      );
      session.show(true);
      final incoming = directory('incoming').groups[FriendsSection.incoming]!;
      answer(
        port,
        FriendsSnapshot(
          groups: {
            FriendsSection.friends: directory(
              'friend',
              ref: 'private-friend',
            ).groups[FriendsSection.friends]!,
            FriendsSection.incoming: incoming,
          },
          results: [],
        ),
      );
      await tester.pump();
      final wire = jsonEncode(views.last), view = MenuFriendsView.parse(wire);
      expect(view.rows.length, 1);
      expect(view.requests.length, 1);
      expect(view.identity?.avatar, isNull);
      expect(wire, isNot(contains('private-ref')));
      expect(wire, isNot(contains('private-friend')));
      final request = view.requests.single.key!;
      // A dangerous command never runs from a single-step 'run'; only the
      // renderer's confirmation dialog sends it, as 'confirm'.
      session.act('run', request, 'block');
      expect(port.writes, isEmpty);
      session.act('search', '', 'fixture');
      final loading = MenuFriendsView.parse(jsonEncode(views.last));
      expect(loading.state, 'loading');
      expect(loading.interactive, true);
      expect(loading.query, 'fixture');
      expect(loading.requests, isEmpty);
      expect(loading.actions, isEmpty);
      expect(session.profileTarget(request), isNull);
      session.dispose();
      // BUILD128 allows more time for the read. Resolve the fixture explicitly.
      answer(port, directory('Late search result'));
      await tester.pump();
      expect(views.last, {'state': 'idle'});
    },
  );

  testWidgets(
    'floating windows paint and receive input above fixed menu chrome',
    (tester) async {
      size(tester, const Size(1600, 900));
      var dismissed = 0;
      await tester.pumpWidget(
        app(
          MenuBridgePreview(
            visible: true,
            onDismiss: () => dismissed++,
            friends: const MenuFriendsView('ready'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('menu-tool-friends')));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('menu-panel-friends'));
      // D1052 通透: the window lets the game through and backs the menu
      // chrome beneath it instead of being opaque.
      expect(tester.widget<Material>(panel).color, BridgeInk.surface);
      expect(
        find.ancestor(of: panel, matching: find.byType(MenuBackdropGuard)),
        findsOneWidget,
      );
      final returnPoint = tester.getCenter(
        find.byKey(const ValueKey('menu-return')),
      );
      final original = tester.getRect(panel);
      // Put the window over the return button, but below its own title bar.
      await tester.drag(
        find.byKey(const ValueKey('menu-move-friends')),
        Offset(
          returnPoint.dx - 150 - original.left,
          returnPoint.dy - 100 - original.top,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(panel).contains(returnPoint), true);
      await tester.tapAt(returnPoint);
      await tester.pumpAndSettle();
      expect(dismissed, 0);
      // Bring the title bar back, then close; uncovered controls work again.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(dismissed, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
