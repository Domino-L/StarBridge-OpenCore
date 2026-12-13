import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_native_popup.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';

Future<void> _rightClick(WidgetTester t, Finder target) async {
  final gesture = await t.startGesture(
    t.getCenter(target),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}

/// The friends panel (small window and game menu): right-click menu (D119),
/// results on their own row, "呼号 @游戏ID", relation words and the quieter
/// header (friends-window upgrade 0.7.4).
void main() {
  testWidgets('friend row right-click: message, profile, copy, then danger', (
    tester,
  ) async {
    final actions = <String>[], chats = <String>[], profiles = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: MenuFriendsPanel(
                embedded: true,
                onClose: () {},
                onAction: (a, k, v) => actions.add('$a/$k/$v'),
                onChat: chats.add,
                onProfile: profiles.add,
                view: const MenuFriendsView(
                  'ready',
                  interactive: true,
                  actions: {
                    'f1': ['remove', 'block'],
                  },
                  chatKeys: {'f1'},
                  gameIds: {'f1': 'raven-2000'},
                  relations: {'f1': 'friend'},
                  rows: [
                    (name: '千禧', presence: 'offline', key: 'f1', avatar: null),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('好友 · 1'), findsOneWidget);
    // D573: with no pending requests the requests row is left out.
    expect(find.text('暂无新申请'), findsNothing);
    // No one online: no "在线 · 0" band.
    expect(find.textContaining('在线 · 0'), findsNothing);
    final row = find.byKey(const ValueKey('friend-open-f1'));
    await _rightClick(tester, row);
    for (final label in [
      '发消息',
      '查看个人页面',
      '复制呼号',
      '复制游戏 ID',
      '移除好友…',
      '屏蔽此人…',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(actions, isEmpty, reason: 'a right-click runs nothing');
    await tester.tap(find.text('发消息'));
    await tester.pumpAndSettle();
    expect(chats, ['f1']);

    await _rightClick(tester, row);
    await tester.tap(find.text('查看个人页面'));
    await tester.pumpAndSettle();
    expect(profiles, ['f1']);

    await _rightClick(tester, row);
    await tester.tap(find.text('屏蔽此人…'));
    await tester.pumpAndSettle();
    expect(find.text('屏蔽此人？'), findsOneWidget);
    expect(actions, isEmpty);
    await tester.tap(
      find.byKey(const ValueKey('starbridge-danger-confirm-action')),
    );
    await tester.pumpAndSettle();
    expect(actions, ['confirm/f1/block']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('results stay on their rows; strangers are not shown offline', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: MenuFriendsPanel(
                embedded: true,
                onClose: () {},
                onAction: (_, _, _) {},
                view: const MenuFriendsView(
                  'ready',
                  interactive: true,
                  section: 'search',
                  query: 'pilot',
                  actions: {
                    'f1': ['cancel', 'block'],
                    'f2': ['send', 'block'],
                  },
                  gameIds: {'f1': 'pilot-one', 'f2': 'pilot-two', 'f3': 'x'},
                  relations: {'f1': 'outgoing', 'f2': 'none', 'f3': 'none'},
                  results: {
                    'f1': (action: 'send', error: null),
                    'f2': (action: 'send', error: 'cooldown'),
                  },
                  kept: {'f3'},
                  rows: [
                    (
                      name: 'Pilot One',
                      presence: 'unknown',
                      key: 'f1',
                      avatar: null,
                    ),
                    (
                      name: 'Pilot Two',
                      presence: 'unknown',
                      key: 'f2',
                      avatar: null,
                    ),
                    (
                      name: 'Gone',
                      presence: 'unknown',
                      key: 'f3',
                      avatar: null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pilot One  @pilot-one'), findsOneWidget);
    expect(find.text('等待对方处理'), findsOneWidget);
    expect(find.text('已发送好友申请'), findsOneWidget);
    expect(find.text('撤回申请'), findsOneWidget);
    expect(find.text('尚未是好友'), findsOneWidget);
    expect(find.text('暂时不能再次发送申请，请稍后再试。'), findsOneWidget);
    expect(find.text('离线'), findsNothing);
    // A kept row shows neither its status nor any command.
    final kept = find.byKey(const ValueKey('friend-row-f3'));
    expect(
      find.descendant(of: kept, matching: find.text('尚未是好友')),
      findsNothing,
    );
    expect(
      find.descendant(of: kept, matching: find.text('添加好友')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final inWindow in [false, true]) {
    testWidgets('right-click closes on window deactivation only in the small '
        'window (inWindow $inWindow)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: MenuFriendsPanel(
                  // The game menu is embedded too; only the window opts in.
                  embedded: true,
                  inWindow: inWindow,
                  onClose: () {},
                  onAction: (_, _, _) {},
                  view: const MenuFriendsView(
                    'ready',
                    interactive: true,
                    actions: {
                      'f1': ['remove', 'block'],
                    },
                    rows: [
                      (name: '千禧', presence: 'online', key: 'f1', avatar: null),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final popup = tester.widget<MenuNativePopup>(
        find.ancestor(
          of: find.byKey(const ValueKey('friend-open-f1')),
          matching: find.byType(MenuNativePopup),
        ),
      );
      expect(popup.contextMenu, isTrue);
      expect(popup.closeOnWindowDeactivate, inWindow);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a kept row sits first, outside the presence groups and counts', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: MenuFriendsPanel(
                embedded: true,
                onClose: () {},
                onAction: (_, _, _) {},
                view: const MenuFriendsView(
                  'ready',
                  interactive: true,
                  relations: {'f1': 'friend', 'f2': 'friend', 'f9': 'none'},
                  results: {'f9': (action: 'remove', error: null)},
                  kept: {'f9'},
                  rows: [
                    (
                      name: 'Online',
                      presence: 'online',
                      key: 'f1',
                      avatar: null,
                    ),
                    (
                      name: 'Offline',
                      presence: 'offline',
                      key: 'f2',
                      avatar: null,
                    ),
                    (
                      name: 'Removed',
                      presence: 'unknown',
                      key: 'f9',
                      avatar: null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('已移除'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Removed')).dy,
      lessThan(tester.getTopLeft(find.text('Online')).dy),
    );
    // Counts leave the kept row out: two friends, one of them offline.
    expect(find.text('好友 · 2'), findsOneWidget);
    expect(find.textContaining('离线 · 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'the open-chat button is the only Tab stop of the row; the menu key '
    'and Shift+F10 open the menu on it and focus comes back (P3-2)',
    (tester) async {
      final profiles = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: MenuFriendsPanel(
                  embedded: true,
                  inWindow: true,
                  onClose: () {},
                  onAction: (_, _, _) {},
                  onChat: (_) {},
                  onProfile: profiles.add,
                  view: const MenuFriendsView(
                    'ready',
                    interactive: true,
                    actions: {
                      'f1': ['remove', 'block'],
                      'f2': ['remove', 'block'],
                    },
                    // Names open the same menu with or without chat.
                    chatKeys: {'f1'},
                    gameIds: {'f1': 'raven-2000', 'f2': 'dove-3000'},
                    relations: {'f1': 'friend', 'f2': 'friend'},
                    rows: [
                      (name: '千禧', presence: 'online', key: 'f1', avatar: null),
                      (name: '白鸽', presence: 'online', key: 'f2', avatar: null),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final open = find.byKey(const ValueKey('friend-open-f1'));
      final regions = find.byType(StarBridgeContextRegion);
      expect(regions, findsNWidgets(2));
      final chatRegion = tester.widget<StarBridgeContextRegion>(regions.at(0));
      final quietRegion = tester.widget<StarBridgeContextRegion>(regions.at(1));
      expect(chatRegion.childOwnsFocus, isTrue);
      // The name owns one menu stop even without chat.
      expect(quietRegion.childOwnsFocus, isTrue);
      final node = chatRegion.focusNode;
      // The node sits on a Focus inside the open-chat button, not around it.
      bool onButton() =>
          node.hasPrimaryFocus &&
          find
              .descendant(
                of: open,
                matching: find.byElementPredicate((e) => e == node.context),
              )
              .evaluate()
              .isNotEmpty;

      node.requestFocus();
      await tester.pump();
      expect(onButton(), isTrue, reason: 'the menu node is the button itself');
      // No invisible stop wrapping the button: going back leaves the row and
      // coming forward lands on the button again in one Tab.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      final before = FocusManager.instance.primaryFocus;
      expect(before, isNot(node));
      expect(
        find
            .ancestor(of: open, matching: find.byType(Focus))
            .evaluate()
            .map((e) => (e.widget as Focus).focusNode),
        isNot(contains(before)),
        reason: 'the previous stop is not a wrapper around the button',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(node.hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('屏蔽此人…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('屏蔽此人…'), findsNothing);
      expect(node.hasPrimaryFocus, isTrue, reason: 'focus back on the button');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.text('屏蔽此人…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(node.hasPrimaryFocus, isTrue);

      // Enter on a row without chat opens the same menu.
      final quiet = quietRegion.focusNode;
      expect(quiet.canRequestFocus, isTrue);
      expect(quiet.skipTraversal, isFalse);
      quiet.requestFocus();
      await tester.pump();
      expect(quiet.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('屏蔽此人…'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(quiet.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(profiles, isEmpty);
      expect(
        find.byKey(const ValueKey('friend-menu-profile-f2')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('friend-menu-profile-f2')));
      await tester.pumpAndSettle();
      expect(profiles, ['f2']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
