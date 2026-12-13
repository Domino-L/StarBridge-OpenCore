import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_social.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_visitor_actions.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';

import 'menu_profiles_session_test.dart' show fixtureProfile;

/// D117 part 2: the visitor buttons on a profile window in the game menu.
/// Command names only; remove and block go through the confirmation dialog,
/// which alone sends 'confirm'.
Future<List<String>> _mount(
  WidgetTester tester,
  MenuProfileSocial social, {
  String handle = 'Fixture-Pilot',
}) async {
  final sent = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: MenuProfileVisitorActions(
            window: 'p1',
            social: social,
            callsign: 'Fixture pilot',
            gameHandle: handle,
            onCommand: (mode, command) => sent.add('$mode/$command'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return sent;
}

MenuProfileSocial _social(
  String relationship, {
  bool busy = false,
  MenuProfileFriendResult? result,
}) => MenuProfileSocial(
  relationship: relationship,
  actions: switch (relationship) {
    'none' => const ['send', 'block'],
    'friend' => const ['remove', 'block'],
    'incoming' => const ['accept', 'reject', 'block'],
    'outgoing' => const ['cancel', 'block'],
    'blocked' => const ['unblock'],
    _ => const [],
  },
  busy: busy,
  result: result,
);

Finder _key(String id) => find.byKey(ValueKey(id));

void main() {
  group('codec', () {
    test('parses relationship and known command names only', () {
      final social = MenuProfileSocial.parse({
        'social': {
          'relationship': 'friend',
          'actions': ['remove', 'block', 'delete-everything', 7],
          'chat': true,
          'targetRef': 'private',
        },
        'friendBusy': true,
        'friendResult': {
          'seq': 2,
          'command': 'remove',
          'status': 'rejected',
          'error': 'cooldown',
        },
      })!;
      expect(social.relationship, 'friend');
      expect(social.actions, ['remove', 'block']);
      expect(social.chat, isTrue);
      expect(social.busy, isTrue);
      expect(social.result!.seq, 2);
      expect(social.result!.error, 'cooldown');
    });

    test('drops unknown relationships and malformed results', () {
      expect(
        MenuProfileSocial.parse({
          'social': {'relationship': 'owner', 'actions': []},
        }),
        isNull,
      );
      expect(MenuProfileSocial.parse({}), isNull);
      for (final bad in [
        {'seq': 0, 'command': 'send', 'status': 'accepted'},
        {'seq': 1, 'command': 'nuke', 'status': 'accepted'},
        {'seq': 1, 'command': 'send', 'status': 'maybe'},
      ]) {
        expect(MenuProfileFriendResult.parse(bad), isNull, reason: '$bad');
      }
      // D117 R1 P2: an unknown error code is dropped, the result is kept.
      for (final error in ['a b', 'notAKnownCode']) {
        final result = MenuProfileFriendResult.parse({
          'seq': 1,
          'command': 'send',
          'status': 'rejected',
          'error': error,
        })!;
        expect(result.error, isNull);
        expect(result.status, 'rejected');
      }
    });

    test('a ready profile view carries the relationship to the window', () {
      final wire = {
        ...MenuProfileView.encode(fixtureProfile),
        'social': {
          'relationship': 'incoming',
          'actions': ['accept', 'reject', 'block'],
          'chat': false,
        },
      };
      final view = MenuProfileView.parse(wire);
      expect(view.state, 'ready');
      expect(view.social!.relationship, 'incoming');
      expect(view.social!.actions, ['accept', 'reject', 'block']);
      expect(
        MenuProfileView.parse(MenuProfileView.encode(fixtureProfile)).social,
        isNull,
      );
    });

    test('a friend command sends mode and command name, nothing else', () {
      expect(
        menuProfileActionArguments(3, 'friend', 'p1', 'confirm', 'block'),
        {
          'opening': 3,
          'action': 'friend',
          'window': 'p1',
          'mode': 'confirm',
          'command': 'block',
        },
      );
      expect(menuProfileActionArguments(3, 'refresh', 'p1', '', ''), {
        'opening': 3,
        'action': 'refresh',
        'window': 'p1',
        'source': '',
        'key': '',
      });
    });
  });

  for (final (relation, inline, menu) in [
    ('none', ['send'], ['block']),
    ('friend', <String>[], ['remove', 'block']),
    ('incoming', ['accept', 'reject'], ['block']),
    ('outgoing', ['cancel'], ['block']),
    ('blocked', <String>[], ['unblock']),
  ]) {
    testWidgets('$relation shows its inline commands and More entries', (
      tester,
    ) async {
      await _mount(tester, _social(relation));
      for (final command in ['accept', 'reject', 'send', 'cancel']) {
        expect(
          _key('menu-profile-friend-$command'),
          inline.contains(command) ? findsOneWidget : findsNothing,
        );
      }
      await tester.tap(_key('menu-profile-more'));
      await tester.pumpAndSettle();
      expect(find.text('复制呼号'), findsOneWidget);
      expect(find.text('复制游戏 ID'), findsOneWidget);
      for (final command in ['remove', 'block', 'unblock']) {
        expect(
          _key('menu-profile-friend-$command'),
          menu.contains(command) ? findsOneWidget : findsNothing,
        );
      }
      // D156–D158 甲 defaults: no room invite and no RSI page in the menu.
      expect(find.textContaining('RSI'), findsNothing);
      expect(find.textContaining('邀请'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('message shows with a chat and opens it', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MenuProfileVisitorActions(
            window: 'p1',
            social: const MenuProfileSocial(
              relationship: 'friend',
              actions: ['remove', 'block'],
              chat: true,
            ),
            callsign: 'Fixture pilot',
            gameHandle: 'Fixture-Pilot',
            onCommand: (_, _) {},
            onMessage: () => opened++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_key('menu-profile-message'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no chat, blocked or no opener: no message button', (
    tester,
  ) async {
    for (final (social, opener) in [
      (_social('friend'), true),
      (
        const MenuProfileSocial(
          relationship: 'blocked',
          actions: ['unblock'],
          chat: true,
        ),
        true,
      ),
      (
        const MenuProfileSocial(
          relationship: 'friend',
          actions: ['remove'],
          chat: true,
        ),
        false,
      ),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MenuProfileVisitorActions(
              window: 'p1',
              social: social,
              callsign: 'Fixture pilot',
              gameHandle: 'Fixture-Pilot',
              onCommand: (_, _) {},
              onMessage: opener ? () {} : null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_key('menu-profile-message'), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  });

  // D163 甲: "View RSI page" opens the game menu's browser through the
  // overlay line's entry, after "copy game ID" and before friend commands.
  Future<List<String>> mountRsi(
    WidgetTester tester, {
    String handle = '@Fixture-Pilot',
    bool opener = true,
    bool busy = false,
  }) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MenuProfileVisitorActions(
            window: 'p1',
            social: _social('friend', busy: busy),
            callsign: 'Fixture pilot',
            gameHandle: handle,
            onCommand: (_, _) {},
            onOpenRsi: opener
                ? (value) async {
                    opened.add(value);
                    return true;
                  }
                : null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_key('menu-profile-more'));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('RSI page sits after copy game ID and opens the handle', (
    tester,
  ) async {
    final opened = await mountRsi(tester);
    expect(find.text('查看 RSI 页面'), findsOneWidget);
    final y = tester.getTopLeft(_key('menu-profile-rsi')).dy;
    expect(
      y,
      greaterThan(tester.getTopLeft(_key('menu-profile-copy-game-id')).dy),
    );
    expect(
      y,
      lessThan(tester.getTopLeft(_key('menu-profile-friend-remove')).dy),
    );
    await tester.tap(_key('menu-profile-rsi'));
    await tester.pumpAndSettle();
    expect(opened, ['Fixture-Pilot']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('RSI page stays usable while a friend command runs', (
    tester,
  ) async {
    final opened = await mountRsi(tester, busy: true);
    await tester.tap(_key('menu-profile-rsi'));
    await tester.pumpAndSettle();
    expect(opened, ['Fixture-Pilot']);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (name, handle, opener) in [
    ('no public handle', '', true),
    ('no menu browser', '@Fixture-Pilot', false),
  ]) {
    testWidgets('$name: no RSI page entry', (tester) async {
      await mountRsi(tester, handle: handle, opener: opener);
      expect(_key('menu-profile-rsi'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('send runs at once as run', (tester) async {
    final sent = await _mount(tester, _social('none'));
    await tester.tap(_key('menu-profile-friend-send'));
    await tester.pumpAndSettle();
    expect(sent, ['run/send']);
    // Waiting for the answer: a second tap sends nothing.
    await tester.tap(_key('menu-profile-friend-send'));
    await tester.pumpAndSettle();
    expect(sent, ['run/send']);
    await tester.pumpWidget(const SizedBox());
  });

  for (final command in ['remove', 'block']) {
    testWidgets('$command asks first and only the dialog sends confirm', (
      tester,
    ) async {
      final sent = await _mount(tester, _social('friend'));
      await tester.tap(_key('menu-profile-more'));
      await tester.pumpAndSettle();
      await tester.tap(_key('menu-profile-friend-$command'));
      await tester.pumpAndSettle();
      expect(_key('starbridge-danger-confirm'), findsOneWidget);
      expect(sent, isEmpty);
      await tester.tap(_key('starbridge-danger-confirm-cancel'));
      await tester.pumpAndSettle();
      expect(sent, isEmpty);

      await tester.tap(_key('menu-profile-more'));
      await tester.pumpAndSettle();
      await tester.tap(_key('menu-profile-friend-$command'));
      await tester.pumpAndSettle();
      await tester.tap(_key('starbridge-danger-confirm-action'));
      await tester.pumpAndSettle();
      expect(sent, ['confirm/$command']);
      await tester.pumpWidget(const SizedBox());
    });
  }

  // D117 R1 P1-3: the question leaves with the window.
  for (final change in ['closed', 'other window']) {
    testWidgets('a $change window retires the open question', (tester) async {
      final sent = <String>[];
      final state = ValueNotifier<String?>('p1');
      addTearDown(state.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<String?>(
              valueListenable: state,
              builder: (_, window, _) => window == null
                  ? const SizedBox()
                  : MenuProfileVisitorActions(
                      window: window,
                      social: _social('friend'),
                      callsign: 'Fixture pilot',
                      gameHandle: 'Fixture-Pilot',
                      onCommand: (mode, command) => sent.add('$mode/$command'),
                    ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('menu-profile-more'));
      await tester.pumpAndSettle();
      await tester.tap(_key('menu-profile-friend-remove'));
      await tester.pumpAndSettle();
      expect(_key('starbridge-danger-confirm'), findsOneWidget);
      state.value = change == 'closed' ? null : 'p2';
      await tester.pumpAndSettle();
      expect(_key('starbridge-danger-confirm'), findsNothing);
      expect(sent, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  // D117 R1 P1-4: a command without an answer does not lock the buttons.
  testWidgets('no answer in time: unknown, read again, commands free', (
    tester,
  ) async {
    final sent = <String>[];
    var refreshed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MenuProfileVisitorActions(
            window: 'p1',
            social: _social('none'),
            callsign: 'Fixture pilot',
            gameHandle: 'Fixture-Pilot',
            answerLimit: const Duration(seconds: 2),
            onCommand: (mode, command) => sent.add('$mode/$command'),
            onRefresh: () => refreshed++,
          ),
        ),
      ),
    );
    await tester.tap(_key('menu-profile-friend-send'));
    await tester.pump();
    await tester.tap(_key('menu-profile-friend-send'));
    await tester.pump(const Duration(seconds: 1));
    expect(sent, ['run/send']);
    expect(refreshed, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(_key('menu-profile-friend-unknown'), findsOneWidget);
    expect(refreshed, 1);
    await tester.tap(_key('menu-profile-friend-send'));
    await tester.pump();
    expect(sent, ['run/send', 'run/send']);
    await tester.pumpWidget(const SizedBox());
  });

  // D117 R2 P1: a result that arrives after the answer limit still
  // replaces "outcome unknown".
  for (final status in ['accepted', 'rejected']) {
    testWidgets('a late $status result replaces outcome unknown', (
      tester,
    ) async {
      final social = ValueNotifier<MenuProfileSocial>(_social('friend'));
      addTearDown(social.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<MenuProfileSocial>(
              valueListenable: social,
              builder: (_, value, _) => MenuProfileVisitorActions(
                window: 'p1',
                social: value,
                callsign: 'Fixture pilot',
                gameHandle: 'Fixture-Pilot',
                answerLimit: const Duration(seconds: 2),
                onCommand: (_, _) {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(_key('menu-profile-more'));
      await tester.pumpAndSettle();
      await tester.tap(_key('menu-profile-friend-block'));
      await tester.pumpAndSettle();
      await tester.tap(_key('starbridge-danger-confirm-action'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(_key('menu-profile-friend-unknown'), findsOneWidget);
      social.value = _social(
        status == 'accepted' ? 'blocked' : 'friend',
        result: MenuProfileFriendResult(
          1,
          'block',
          status,
          status == 'accepted' ? null : 'cooldown',
        ),
      );
      await tester.pumpAndSettle();
      expect(_key('menu-profile-friend-unknown'), findsNothing);
      expect(_key('menu-profile-friend-result'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('unblock runs at once without a dialog', (tester) async {
    final sent = await _mount(tester, _social('blocked'));
    await tester.tap(_key('menu-profile-more'));
    await tester.pumpAndSettle();
    await tester.tap(_key('menu-profile-friend-unblock'));
    await tester.pumpAndSettle();
    expect(_key('starbridge-danger-confirm'), findsNothing);
    expect(sent, ['run/unblock']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the primary engine busy flag disables the commands', (
    tester,
  ) async {
    final sent = await _mount(tester, _social('none', busy: true));
    await tester.tap(_key('menu-profile-friend-send'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a newer result shows its copy and frees the buttons', (
    tester,
  ) async {
    final sent = <String>[];
    Widget page(MenuProfileSocial social) => MaterialApp(
      home: Scaffold(
        body: MenuProfileVisitorActions(
          window: 'p1',
          social: social,
          callsign: 'Fixture pilot',
          gameHandle: 'Fixture-Pilot',
          onCommand: (mode, command) => sent.add('$mode/$command'),
        ),
      ),
    );
    await tester.pumpWidget(page(_social('none')));
    await tester.tap(_key('menu-profile-friend-send'));
    await tester.pump();
    await tester.pumpWidget(
      page(
        _social(
          'none',
          result: const MenuProfileFriendResult(
            1,
            'send',
            'rejected',
            'cooldown',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_key('menu-profile-friend-result'), findsOneWidget);
    expect(find.text('friends.cooldown'), findsNothing);
    await tester.tap(_key('menu-profile-friend-send'));
    await tester.pump();
    expect(sent, ['run/send', 'run/send']);
    await tester.pumpWidget(const SizedBox());
  });

  // D117 R1 P2: no usable relationship: copy entries stay, no commands, no
  // message; a failed read offers a retry.
  testWidgets('a failed relationship read keeps copy and offers retry', (
    tester,
  ) async {
    var refreshed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: MenuProfileVisitorActions(
              window: 'p1',
              social: MenuProfileSocial.parse({
                'social': {
                  'relationship': 'unknown',
                  'actions': ['remove', 'block'],
                  'chat': true,
                  'failed': true,
                },
              })!,
              callsign: 'Fixture pilot',
              gameHandle: 'Fixture-Pilot',
              onCommand: (_, _) {},
              onMessage: () {},
              onRefresh: () => refreshed++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_key('menu-profile-message'), findsNothing);
    expect(find.text('好友关系没读到。'), findsOneWidget);
    await tester.tap(_key('menu-profile-social-retry'));
    await tester.pumpAndSettle();
    expect(refreshed, 1);
    await tester.tap(_key('menu-profile-more'));
    await tester.pumpAndSettle();
    expect(find.text('复制呼号'), findsOneWidget);
    expect(find.text('复制游戏 ID'), findsOneWidget);
    for (final command in ['remove', 'block', 'unblock']) {
      expect(_key('menu-profile-friend-$command'), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('not read yet: copy entries only, no failure line', (
    tester,
  ) async {
    await _mount(
      tester,
      const MenuProfileSocial(relationship: 'unknown', actions: []),
    );
    expect(_key('menu-profile-social-failed'), findsNothing);
    await tester.tap(_key('menu-profile-more'));
    await tester.pumpAndSettle();
    expect(find.text('复制呼号'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // Review 12-03 P2-1: a read that found no relationship greys message and
  // add with a visible reason and a retry; never hides them silently.
  testWidgets('a relationship the Host could not find says so', (tester) async {
    final social = MenuProfileSocial.parse({
      'social': {
        'relationship': 'unknown',
        'actions': <String>[],
        'missing': true,
      },
    })!;
    expect(social.missing, isTrue);
    await _mount(tester, social);
    for (final id in ['message', 'send']) {
      expect(
        tester
            .widget<BridgeMenuAction>(_key('menu-profile-unknown-$id'))
            .onPressed,
        isNull,
      );
    }
    expect(find.text('没查到你和对方的好友关系。'), findsOneWidget);
    expect(_key('menu-profile-social-loading'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a relationship being read says so', (tester) async {
    await _mount(
      tester,
      MenuProfileSocial.parse({
        'social': {
          'relationship': 'unknown',
          'actions': <String>[],
          'reading': true,
        },
      })!,
    );
    expect(find.text('正在读取好友关系…'), findsOneWidget);
    expect(_key('menu-profile-unknown-send'), findsOneWidget);
    expect(_key('menu-profile-social-failed'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  // D117 R2 P2: a "message" click that met a renewing read says so until
  // "message" is usable again; an old count on mount says nothing.
  testWidgets('a missed message click shows a notice until chat is back', (
    tester,
  ) async {
    Future<void> show(MenuProfileSocial social) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MenuProfileVisitorActions(
              window: 'p1',
              social: social,
              callsign: 'Fixture pilot',
              gameHandle: 'Fixture-Pilot',
              onCommand: (_, _) {},
              onMessage: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    const notice = '好友关系正在更新，请稍后再点“发消息”。';
    await show(
      const MenuProfileSocial(
        relationship: 'friend',
        actions: ['remove'],
        busy: true,
        chatMissed: 2,
      ),
    );
    expect(find.text(notice), findsNothing);
    await show(
      const MenuProfileSocial(
        relationship: 'friend',
        actions: ['remove'],
        busy: true,
        chatMissed: 3,
      ),
    );
    expect(find.text(notice), findsOneWidget);
    await show(
      const MenuProfileSocial(
        relationship: 'friend',
        actions: ['remove'],
        chat: true,
        chatMissed: 3,
      ),
    );
    expect(find.text(notice), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('codec: unknown keeps no commands or chat; counts are checked', () {
    final social = MenuProfileSocial.parse({
      'social': {
        'relationship': 'unknown',
        'actions': ['block'],
        'chat': true,
        'failed': true,
      },
      'chatMissed': 4,
    })!;
    expect(social.actions, isEmpty);
    expect(social.chat, isFalse);
    expect(social.failed, isTrue);
    expect(social.chatMissed, 4);
    final known = MenuProfileSocial.parse({
      'social': {'relationship': 'friend', 'actions': [], 'failed': true},
      'chatMissed': -1,
    })!;
    expect(known.failed, isFalse);
    expect(known.chatMissed, 0);
  });

  // D117 P2 review: the "updating" notice belongs to the re-read. Once the
  // re-read ends (not busy) it goes, whatever the relationship became; while
  // the window is still busy it stays.
  for (final (name, after, stays) in [
    (
      'friend with chat',
      const MenuProfileSocial(
        relationship: 'friend',
        actions: ['remove', 'block'],
        chat: true,
        chatMissed: 1,
      ),
      false,
    ),
    (
      'friend without chat',
      const MenuProfileSocial(
        relationship: 'friend',
        actions: ['remove', 'block'],
        chatMissed: 1,
      ),
      false,
    ),
    (
      'none',
      const MenuProfileSocial(
        relationship: 'none',
        actions: ['send', 'block'],
        chatMissed: 1,
      ),
      false,
    ),
    (
      'incoming',
      const MenuProfileSocial(
        relationship: 'incoming',
        actions: ['accept', 'reject', 'block'],
        chatMissed: 1,
      ),
      false,
    ),
    (
      'outgoing',
      const MenuProfileSocial(
        relationship: 'outgoing',
        actions: ['cancel', 'block'],
        chatMissed: 1,
      ),
      false,
    ),
    (
      'blocked',
      const MenuProfileSocial(
        relationship: 'blocked',
        actions: ['unblock'],
        chatMissed: 1,
      ),
      false,
    ),
    (
      'unknown (failed read)',
      const MenuProfileSocial(
        relationship: 'unknown',
        actions: [],
        failed: true,
        chatMissed: 1,
      ),
      false,
    ),
    (
      'still busy',
      const MenuProfileSocial(
        relationship: 'none',
        actions: ['send', 'block'],
        busy: true,
        chatMissed: 1,
      ),
      true,
    ),
  ]) {
    testWidgets('the updating notice after the re-read: $name', (tester) async {
      Future<void> show(MenuProfileSocial social) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MenuProfileVisitorActions(
                window: 'p1',
                social: social,
                callsign: 'Fixture pilot',
                gameHandle: 'Fixture-Pilot',
                onCommand: (_, _) {},
                onMessage: () {},
                onRefresh: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(
        const MenuProfileSocial(
          relationship: 'friend',
          actions: ['remove'],
          busy: true,
        ),
      );
      await show(
        const MenuProfileSocial(
          relationship: 'friend',
          actions: ['remove'],
          busy: true,
          chatMissed: 1,
        ),
      );
      expect(_key('menu-profile-chat-missed'), findsOneWidget);
      await show(after);
      expect(
        _key('menu-profile-chat-missed'),
        stays ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
