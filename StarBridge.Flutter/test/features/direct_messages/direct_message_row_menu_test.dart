import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_directory.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../friends/social_layout_test.dart' show app;
import '../friends/user_interaction_test.dart' show MenuPort;

const _friendRef = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _peerRef = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _soloRef = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';

class _Chats implements DirectMessagesPort {
  final rows = [
    Conversation(
      _friendRef,
      'Alpha',
      'hi',
      DateTime.utc(2026),
      0,
      'friend',
      gameId: 'Alpha_Id',
    ),
    Conversation(
      _peerRef,
      'Peer',
      'hello',
      DateTime.utc(2026),
      0,
      'none',
      gameId: 'Peer_Handle',
    ),
    // No callsign: the name is the game ID.
    Conversation(
      _soloRef,
      'Solo_Id',
      'yo',
      DateTime.utc(2026),
      0,
      'friend',
      gameId: 'Solo_Id',
    ),
  ];
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async => rows;
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => DirectPage(ref, const [], 0, 0, false, 'friend');
  @override
  void cancel() {}
  @override
  Future<void> close() async {}
}

class _CountingPort extends MenuPort {
  final targets = <UserTarget>[];
  Completer<FriendCommandResult>? heldExecute;
  @override
  Future<FriendRow?> social(UserTarget target) {
    targets.add(target);
    return super.social(target);
  }

  @override
  Future<FriendCommandResult> execute(String action, String reference) async {
    final result = await super.execute(action, reference);
    return heldExecute?.future ?? result;
  }
}

Future<void> _rightClick(WidgetTester t, Finder target) async {
  final gesture = await t.startGesture(
    t.getCenter(target),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}

Finder _row(String ref) => find.byKey(ValueKey(('chat-conversation', ref)));

/// Chat list right-click (context menus, batch 2): existing actions only.
void main() {
  late _CountingPort port;
  late DirectMessagesModule module;
  late List<String> opened, clipboard;

  Future<void> pump(
    WidgetTester tester, {
    bool scope = true,
    void Function(Conversation)? onOpenProfile,
  }) async {
    tester.view.physicalSize = const Size(800, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    port = _CountingPort();
    addTearDown(port.changes.close);
    module = DirectMessagesModule(_Chats());
    await module.refresh();
    opened = [];
    clipboard = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    Widget page(Widget child) => scope
        ? UserInteractionScope(
            navigation: UserPageNavigation()..open = (_, _, _) async {},
            port: port,
            child: child,
          )
        : child;
    await tester.pumpWidget(
      app(
        page(
          Column(
            children: [
              TextButton(
                key: const Key('before'),
                onPressed: () {},
                child: const Text('before'),
              ),
              Expanded(
                child: DirectMessageDirectory(
                  module: module,
                  search: '',
                  onOpen: (row) async => opened.add(row.ref),
                  onOpenProfile: onOpenProfile,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    module.dispose();
  }

  testWidgets('a stranger offers add friend after one read; it runs on the '
      'reference that read returned', (tester) async {
    await pump(tester);
    await _rightClick(tester, _row(_peerRef));
    for (final label in ['发消息', '添加好友', '查看个人页面', '复制呼号', '复制游戏 ID']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(port.targets, hasLength(1));
    expect(port.targets.single.source, 'conversation');
    expect(port.targets.single.reference, _peerRef);
    expect(port.writes, 0, reason: 'opening the menu runs nothing');

    await tester.tap(find.text('添加好友'));
    await tester.pumpAndSettle();
    expect(port.writes, 1);
    expect(port.lastAction, 'send');
    expect(port.lastRef, 'c' * 32);
    expect(find.text('已发送好友申请。'), findsOneWidget);
    expect(find.textContaining('friends.'), findsNothing);

    await _rightClick(tester, _row(_peerRef));
    expect(port.targets, hasLength(2), reason: 'a spent reference reads again');
    await tester.tap(find.text('复制游戏 ID'));
    await tester.pumpAndSettle();
    expect(clipboard, ['Peer_Handle']);

    await _rightClick(tester, _row(_peerRef));
    await tester.tap(find.text('发消息'));
    await tester.pumpAndSettle();
    expect(opened, [_peerRef]);
    expect(tester.takeException(), isNull);
    await done(tester);
  });

  for (final (relationship, offered, label, missing) in [
    ('incoming', ['accept', 'reject', 'block'], '接受', ['撤回申请', '添加好友']),
    ('incoming', ['accept', 'reject', 'block'], '拒绝', ['撤回申请', '添加好友']),
    ('outgoing', ['cancel', 'block'], '撤回申请', ['接受', '拒绝', '添加好友']),
  ]) {
    testWidgets('a pending request offers what the server allows: $label', (
      tester,
    ) async {
      await pump(tester);
      port.row = FriendRow(
        'Peer',
        'Peer_Handle',
        relationship,
        DateTime.utc(2026),
        targetRef: 'f' * 32,
        actions: offered,
      );
      await _rightClick(tester, _row(_peerRef));
      expect(find.text(label), findsOneWidget);
      for (final other in missing) {
        expect(find.text(other), findsNothing, reason: other);
      }
      if (relationship == 'incoming') {
        // Both answers are offered, accept first (as the friends card and
        // the avatar menu order them) (R1 P3-1).
        expect(find.text('接受'), findsOneWidget);
        expect(find.text('拒绝'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('接受')).dy,
          lessThan(tester.getTopLeft(find.text('拒绝')).dy),
        );
      }
      // Blocking stays on the friends page with its confirmation (D118).
      expect(find.textContaining('屏蔽'), findsNothing);
      expect(port.writes, 0);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(port.writes, 1);
      expect(port.lastAction, switch (label) {
        '接受' => 'accept',
        '拒绝' => 'reject',
        _ => 'cancel',
      });
      expect(port.lastRef, 'f' * 32);
      // The result bar says what happened for this very action (R1 P3-2).
      expect(
        find.text(switch (label) {
          '接受' => '已添加为好友。',
          '拒绝' => '已拒绝好友申请。',
          _ => '好友申请已撤回。',
        }),
        findsOneWidget,
      );
      expect(find.textContaining('friends.'), findsNothing);
      // The reference is spent: the next opening reads again.
      final reads = port.targets.length;
      await _rightClick(tester, _row(_peerRef));
      expect(port.targets.length, reads + 1);
      await done(tester);
    });
  }

  testWidgets('a friend has no add friend and needs no read', (tester) async {
    await pump(tester);
    await _rightClick(tester, _row(_friendRef));
    expect(find.text('发消息'), findsOneWidget);
    expect(find.text('添加好友'), findsNothing);
    expect(port.targets, isEmpty);
    await tester.tap(find.text('复制呼号'));
    await tester.pumpAndSettle();
    expect(clipboard, ['Alpha']);
    expect(port.writes, 0);
    await done(tester);
  });

  testWidgets('an account change while open drops the add friend item', (
    tester,
  ) async {
    await pump(tester);
    await _rightClick(tester, _row(_peerRef));
    expect(find.text('添加好友'), findsOneWidget);
    port.changes.add(null);
    await tester.pumpAndSettle();
    expect(find.text('添加好友'), findsNothing);
    expect(port.writes, 0);
    await done(tester);
  });

  testWidgets('an account change before the read returns offers nothing', (
    tester,
  ) async {
    await pump(tester);
    port.held = Completer<FriendRow?>();
    await _rightClick(tester, _row(_peerRef));
    expect(find.text('复制游戏 ID'), findsOneWidget);
    expect(find.text('添加好友'), findsNothing, reason: 'read still pending');
    port.changes.add(null);
    await tester.pump();
    port.held!.complete(port.row);
    await tester.pumpAndSettle();
    expect(find.text('添加好友'), findsNothing);
    expect(port.writes, 0);
    await done(tester);
  });

  testWidgets('an account change during add friend shows no stale result', (
    tester,
  ) async {
    await pump(tester);
    port.heldExecute = Completer<FriendCommandResult>();
    await _rightClick(tester, _row(_peerRef));
    await tester.tap(find.text('添加好友'));
    await tester.pump();
    expect(port.writes, 1);
    port.changes.add(null);
    await tester.pump();
    port.heldExecute!.complete(const FriendCommandResult('accepted'));
    await tester.pumpAndSettle();
    expect(find.text('已发送好友申请。'), findsNothing);
    await done(tester);
  });

  testWidgets('without an interaction scope (popped-out chat window) the '
      'page profile opener is used; a row without a callsign copies only its '
      'game ID', (tester) async {
    final profiles = <String>[];
    await pump(
      tester,
      scope: false,
      onOpenProfile: (row) => profiles.add(row.ref),
    );
    await _rightClick(tester, _row(_friendRef));
    await tester.tap(find.text('查看个人页面'));
    await tester.pumpAndSettle();
    expect(profiles, [_friendRef]);
    expect(port.targets, isEmpty);

    await _rightClick(tester, _row(_soloRef));
    expect(find.text('复制呼号'), findsNothing);
    await tester.tap(find.text('复制游戏 ID'));
    await tester.pumpAndSettle();
    expect(clipboard, ['Solo_Id']);
    await done(tester);
  });

  testWidgets('the row is its own only Tab stop; the menu key and Shift+F10 '
      'open the menu on it and focus comes back', (tester) async {
    await pump(tester);
    final region = tester.widget<StarBridgeContextRegion>(
      find.ancestor(
        of: _row(_friendRef),
        matching: find.byType(StarBridgeContextRegion),
      ),
    );
    expect(region.childOwnsFocus, isTrue);
    final node = region.focusNode;
    node.requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    expect(
      find.descendant(
        of: _row(_friendRef),
        matching: find.byElementPredicate((e) => e == node.context),
        matchRoot: true,
      ),
      findsOneWidget,
      reason: 'the menu node is the row control itself',
    );
    // Back leaves the row without stopping on a wrapper around it; one Tab
    // forward lands on the row again.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    final before = FocusManager.instance.primaryFocus;
    expect(before, isNot(node));
    expect(
      find
          .ancestor(of: _row(_friendRef), matching: find.byType(Focus))
          .evaluate()
          .map((e) => (e.widget as Focus).focusNode),
      isNot(contains(before)),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('复制呼号'), findsOneWidget);
    expect(nativeViewportMenus.value, 1, reason: 'native viewport lease held');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('复制呼号'), findsNothing);
    expect(nativeViewportMenus.value, 0, reason: 'lease returned on close');
    expect(node.hasPrimaryFocus, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('复制呼号'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    expect(opened, isEmpty, reason: 'the keyboard menu did not open the chat');
    // Enter on the row still opens the conversation.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened, [_friendRef]);
    await done(tester);
  });
}
