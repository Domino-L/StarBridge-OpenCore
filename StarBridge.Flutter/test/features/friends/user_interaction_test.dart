import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/bridge_user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_snapshot_wire.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_backdrop.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_catalog.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../communities/community_visitor_profile_test.dart'
    show VisitorPort, visitorPayload;
import '../communities/bridge_communities_test.dart' show CommunityHarness;
import 'social_layout_test.dart' show app, loadFonts;

class MenuPort extends VisitorPort {
  Completer<FriendRow?>? held;
  int writes = 0;
  String? lastAction, lastRef;
  FriendCommandResult commandResult = const FriendCommandResult('accepted');
  FriendRow? row = FriendRow(
    'Peer',
    'Peer_Handle',
    'none',
    DateTime.utc(2026),
    targetRef: 'c' * 32,
    chatTargetRef: 'd' * 32,
    actions: ['send'],
  );
  @override
  Future<FriendRow?> social(UserTarget target) async => held?.future ?? row;
  @override
  Future<FriendCommandResult> execute(String action, String reference) async {
    writes++;
    lastAction = action;
    lastRef = reference;
    return commandResult;
  }
}

class WallpaperMenuPort extends MenuPort {
  String wallpaperId = 'formation-flight';
  bool restricted = false, failProfile = false;
  Completer<PersonalProfileSnapshot>? heldProfile;
  int profileReads = 0;

  @override
  Future<PersonalProfileSnapshot> profile(UserTarget target) async {
    profileReads++;
    if (heldProfile != null) return heldProfile!.future;
    if (failProfile) throw StateError('Synthetic profile failure');
    return parsePersonalProfileSnapshot(
      restricted
          ? {
              'schemaVersion': 1,
              'editable': false,
              'restricted': true,
              'visibility': 'private',
              'publicHeader': {'callSign': 'Peer'},
            }
          : {
              ...visitorPayload,
              'profile': {
                ...(visitorPayload['profile']! as Map<String, Object?>),
                'wallpaperId': wallpaperId,
              },
            },
    );
  }
}

void main() {
  setUpAll(loadFonts);
  const target = UserTarget('friend', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
  for (final (relation, restricted, id, fails, expected) in [
    ('friend', false, 'formation-flight', false, 'formation-flight'),
    (
      'none',
      true,
      'formation-flight',
      false,
      PersonalProfileWallpaperCatalog.pageDefaultId,
    ),
    ('none', false, 'formation-flight', false, 'formation-flight'),
    (
      'friend',
      false,
      'none',
      false,
      PersonalProfileWallpaperCatalog.pageDefaultId,
    ),
    (
      'friend',
      false,
      'unknown-wallpaper',
      false,
      PersonalProfileWallpaperCatalog.pageDefaultId,
    ),
    (
      'friend',
      false,
      'formation-flight',
      true,
      PersonalProfileWallpaperCatalog.pageDefaultId,
    ),
  ]) {
    testWidgets('mini card wallpaper $relation restricted=$restricted '
        'id=$id fails=$fails', (tester) async {
      final p = WallpaperMenuPort()
        ..restricted = restricted
        ..wallpaperId = id
        ..failProfile = fails
        ..row = FriendRow('Peer', 'Peer_Handle', relation, DateTime.utc(2026));
      addTearDown(p.changes.close);
      await tester.pumpWidget(
        app(
          UserInteractionScope(
            navigation: UserPageNavigation()..open = (_, _, _) async {},
            port: p,
            child: const Center(
              child: UserAvatarMenu(
                name: 'Peer',
                target: target,
                child: SizedBox(width: 48, height: 48),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PersonalProfileWallpaperBackdrop>(
              find.byType(PersonalProfileWallpaperBackdrop),
            )
            .wallpaperId,
        expected,
      );
      // The visitor page's own verdict greys 查看个人页面 with its reason.
      final view = find.byKey(const ValueKey<Object>('avatar-view-profile'));
      final reason = find.descendant(
        of: view,
        matching: find.text(
          AppStrings.of(tester.element(view)).text('avatar.profileNotVisible'),
        ),
      );
      expect(tester.widget<MenuItemButton>(view).onPressed == null, restricted);
      expect(reason, restricted ? findsOneWidget : findsNothing);
      expect(p.profileReads, 1);
      expect(p.writes, 0);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final retirement in ['timeout', 'close', 'target', 'invalidation']) {
    testWidgets('mini card discards a wallpaper after $retirement', (
      tester,
    ) async {
      final pending = Completer<PersonalProfileSnapshot>();
      final p = WallpaperMenuPort()..heldProfile = pending;
      addTearDown(p.changes.close);
      final navigation = UserPageNavigation()..open = (_, _, _) async {};
      Widget menu(UserTarget who) => app(
        UserInteractionScope(
          navigation: navigation,
          port: p,
          child: Center(
            child: UserAvatarMenu(
              name: 'Peer',
              target: who,
              child: const SizedBox(width: 48, height: 48),
            ),
          ),
        ),
      );
      await tester.pumpWidget(menu(target));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(p.profileReads, 1);
      switch (retirement) {
        case 'timeout':
          await tester.pump(const Duration(seconds: 6));
        case 'close':
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        case 'target':
          await tester.pumpWidget(menu(UserTarget('friend', 'b' * 32)));
        case 'invalidation':
          p.changes.add(null);
      }
      await tester.pumpAndSettle();
      pending.complete(
        parsePersonalProfileSnapshot({
          ...visitorPayload,
          'profile': {
            ...(visitorPayload['profile']! as Map<String, Object?>),
            'wallpaperId': 'formation-flight',
          },
        }),
      );
      await tester.pumpAndSettle();
      for (final banner in tester.widgetList<PersonalProfileWallpaperBackdrop>(
        find.byType(PersonalProfileWallpaperBackdrop),
      )) {
        expect(
          banner.wallpaperId,
          PersonalProfileWallpaperCatalog.pageDefaultId,
        );
      }
      expect(p.profileReads, 1);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final entry in {
    'users.targetChanged': 'profile.visitor.refreshSource',
    'communities.refreshRequired': 'profile.visitor.refreshSource',
    'profile.visitor_not_visible': 'profile.visitor.notVisible',
    'profile.visitor_identity_unavailable':
        'profile.visitor.identityUnavailable',
    'profile.visitor_unavailable': 'profile.visitor.identityUnavailable',
    'account.reauthorization_required': 'profile.visitor.accountRequired',
    'bridge.timeout': 'profile.visitor.readTimeout',
  }.entries) {
    test('visitor read preserves recovery category ${entry.key}', () async {
      final h = CommunityHarness(
        legacy: true,
        capabilities: ['users.interaction'],
        error: entry.key,
      );
      final p = BridgeUserInteraction(h.session);
      addTearDown(() async {
        await p.close();
        await h.close();
      });
      expect((await p.profile(target)).failureKey, entry.value);
      expect(h.requests.where((r) => r.name == 'users.profile').length, 1);
      expect(h.requests.where((r) => r.name == 'users.social'), isEmpty);
    });
  }
  testWidgets('changed room profile shows the room-specific recovery message', (
    tester,
  ) async {
    const key = 'profile.visitor.roomTargetGone';
    const roomCopy = '邀请已失效，或对方已不在这个房间，请刷新后再试。';
    expect(AppStrings.resolve(const Locale('zh', 'CN')).text(key), roomCopy);
    expect(
      AppStrings.resolve(const Locale('zh', 'TW')).text(key),
      '邀請已失效，或對方已不在這個房間，請重新整理後再試。',
    );
    expect(
      AppStrings.resolve(const Locale('en')).text(key),
      'The invitation has expired or this player has left the room. Refresh and try again.',
    );
    final h = CommunityHarness(
      legacy: true,
      capabilities: ['users.interaction'],
      error: 'users.targetChanged',
    );
    final port = BridgeUserInteraction(h.session);
    addTearDown(() async {
      await port.close();
      await h.close();
    });
    const room = UserTarget('room', 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb');
    Future<void> show(UserTarget target) async {
      await tester.pumpWidget(app(UserProfilePage(port: port, target: target)));
      await tester.pumpAndSettle();
    }

    await show(room);
    expect(find.text(roomCopy), findsOneWidget);
    await show(target);
    expect(find.text('这个入口已更新。请返回列表，刷新后重新打开。'), findsOneWidget);
    expect(find.text(roomCopy), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('friend command failures read as sentences, never raw keys', () {
    for (final locale in AppStrings.supportedLocales) {
      final strings = AppStrings.resolve(locale);
      for (final code in friendCommandErrorKeys) {
        final key = friendCommandMessageKey(
          FriendCommandResult('rejected', error: code),
          'send',
        );
        expect(key, 'friends.$code');
        expect(strings.text(key), isNot(key), reason: '$locale $code');
        expect(strings.text(key), isNot(startsWith('friends.')));
      }
      // An unknown code falls back to the general refusal, never a raw key.
      expect(
        friendCommandMessageKey(
          const FriendCommandResult('rejected', error: 'surpriseCode'),
          'send',
        ),
        'friends.rejected',
      );
      expect(
        friendCommandMessageKey(const FriendCommandResult('rejected'), 'send'),
        'friends.rejected',
      );
      expect(
        friendCommandMessageKey(const FriendCommandResult('unknown'), 'send'),
        'friends.outcomeUnknown',
      );
      expect(
        friendCommandMessageKey(const FriendCommandResult('accepted'), 'send'),
        'friends.success.send',
      );
      expect(strings.text('friends.rejected'), isNot('friends.rejected'));
    }
  });
  for (final (code, text) in [
    ('cooldown', '暂时不能再次发送申请，请稍后再试。'),
    ('tooManyPending', '待处理的申请过多，请先撤回部分发出的申请。'),
    ('surpriseCode', '服务器未接受这次操作，请刷新核对当前关系。'),
  ]) {
    testWidgets('avatar menu shows the sentence for a $code refusal', (
      tester,
    ) async {
      final p = MenuPort()
        ..commandResult = FriendCommandResult('rejected', error: code);
      addTearDown(p.changes.close);
      final nav = UserPageNavigation()..open = (_, _, _) async {};
      await tester.pumpWidget(
        app(
          UserInteractionScope(
            navigation: nav,
            port: p,
            child: const Center(
              child: UserAvatarMenu(
                name: 'Peer',
                target: target,
                child: SizedBox(width: 48, height: 48),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, '添加好友'));
      await tester.pumpAndSettle();
      expect(p.writes, 1);
      expect(find.text(text), findsOneWidget);
      expect(find.textContaining('friends.'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
    'avatar menu scrolls to social actions after profile facts load',
    (tester) async {
      final profile = Completer<PersonalProfileSnapshot>();
      final p = WallpaperMenuPort()..heldProfile = profile;
      addTearDown(p.changes.close);
      await tester.pumpWidget(
        app(
          UserInteractionScope(
            navigation: UserPageNavigation()..open = (_, _, _) async {},
            port: p,
            child: const Center(
              child: UserAvatarMenu(
                name: 'Peer',
                target: target,
                child: SizedBox(width: 48, height: 48),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      final add = find.widgetWithText(MenuItemButton, '添加好友');
      expect(add.hitTestable(), findsOneWidget);
      profile.complete(
        parsePersonalProfileSnapshot({
          ...visitorPayload,
          'profile': {
            ...(visitorPayload['profile']! as Map<String, Object?>),
            'salute': {'count': 5, 'thisWeek': 1, 'salutedToday': false},
            'achievementProgress': [
              {'groupId': 'journey', 'earned': 1, 'total': 3},
            ],
          },
        }),
      );
      await tester.pumpAndSettle();
      final facts = find.byKey(const ValueKey('profile-mini-progress'));
      expect(facts.hitTestable(), findsOneWidget);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(facts),
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pumpAndSettle();
      expect(p.writes, 0);
      expect(add.hitTestable(), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(p.writes, 1);
      expect(p.lastAction, 'send');
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'avatar menu never writes until explicitly selected; self has no social actions',
    (tester) async {
      final p = MenuPort();
      addTearDown(p.changes.close);
      final nav = UserPageNavigation()
        ..open = (_, _, _) async {}
        ..openSelf = (_) async {};
      Widget menu(bool self) => app(
        UserInteractionScope(
          navigation: nav,
          port: p,
          child: Center(
            child: UserAvatarMenu(
              name: 'Peer',
              target: target,
              isSelf: self,
              child: const SizedBox(width: 48, height: 48),
            ),
          ),
        ),
      );
      await tester.pumpWidget(menu(false));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(p.writes, 0);
      expect(find.widgetWithText(MenuItemButton, '发消息'), findsOneWidget);
      await tester.tap(find.widgetWithText(MenuItemButton, '添加好友'));
      await tester.pumpAndSettle();
      expect(p.writes, 1);
      expect(p.lastAction, 'send');
      expect(p.lastRef, 'c' * 32);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(menu(true));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MenuItemButton, '添加好友'), findsNothing);
      expect(find.widgetWithText(MenuItemButton, '发消息'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final readFails in [false, true]) {
    testWidgets('avatar message stays disabled during social read and after '
        '${readFails ? 'failure' : 'a non-friend result'}', (tester) async {
      final reply = Completer<FriendRow?>();
      final p = MenuPort()..held = reply;
      addTearDown(p.changes.close);
      final nav = UserPageNavigation()..open = (_, _, _) async {};
      await tester.pumpWidget(
        app(
          UserInteractionScope(
            navigation: nav,
            port: p,
            child: const Center(
              child: UserAvatarMenu(
                name: 'Peer',
                target: target,
                child: SizedBox(width: 48, height: 48),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final avatar = find.byType(UserAvatarMenu);
      final strings = AppStrings.of(tester.element(avatar));
      final message = find.byKey(const ValueKey<Object>('avatar-send-message'));
      void expectDisabled(String reasonKey) {
        expect(tester.widget<MenuItemButton>(message).onPressed, isNull);
        expect(
          find.descendant(
            of: message,
            matching: find.text(strings.text(reasonKey)),
          ),
          findsOneWidget,
        );
      }

      // D565: a left click opens the profile; the menu is the right click.
      await tester.tap(avatar, buttons: kSecondaryButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expectDisabled('friends.loading');
      if (readFails) {
        reply.completeError(StateError('Synthetic read failure'));
      } else {
        reply.complete(
          FriendRow('Peer', 'Peer_Handle', 'none', DateTime.utc(2026)),
        );
      }
      await tester.pumpAndSettle();
      expectDisabled(
        readFails ? 'avatar.socialFailed' : 'avatar.messageNeedsFriend',
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('account invalidation discards a pending menu response', (
    tester,
  ) async {
    final p = MenuPort()..held = Completer<FriendRow?>();
    addTearDown(p.changes.close);
    await tester.pumpWidget(
      app(
        UserInteractionScope(
          navigation: UserPageNavigation(),
          port: p,
          child: Center(
            child: UserAvatarMenu(
              name: 'Peer',
              target: target,
              child: const SizedBox(width: 48, height: 48),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(UserAvatarMenu));
    await tester.pump();
    p.changes.add(null);
    await tester.pump();
    p.held!.complete(p.row);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, '添加好友'), findsNothing);
    expect(p.writes, 0);
    await tester.pumpWidget(const SizedBox());
  });
  test('generic visitor bridge requires read-only results and discards late account results', () async {
    final h = CommunityHarness(
      legacy: true,
      capabilities: ['users.interaction'],
      responses: {'users.profile': visitorPayload},
    );
    final p = BridgeUserInteraction(h.session);
    addTearDown(() async {
      await p.close();
      await h.close();
    });
    expect((await p.profile(target)).callSign, 'Visitor Pilot');
    expect(h.requests.last.payload, {'schemaVersion': 1, ...target.payload});
  });
  test('avatar social parser accepts exact nonfriend target but no automatic command', () async {
    final h = CommunityHarness(
      legacy: true,
      capabilities: ['users.interaction'],
      responses: {
        'users.social': {
          'schemaVersion': 1,
          'query': null,
          'friends': [],
          'incoming': [],
          'outgoing': [],
          'blocked': [],
          'results': [
            {
              'callsign': 'Peer',
              'gameId': 'Peer_Handle',
              'relationship': 'none',
              'updatedAt': '2026-09-21T00:00:00Z',
              'targetRef': 'c' * 32,
              'chatTargetRef': 'd' * 32,
              'conversationKey': 'e' * 64,
              'actions': ['send', 'block'],
            },
          ],
        },
      },
    );
    final p = BridgeUserInteraction(h.session);
    addTearDown(() async {
      await p.close();
      await h.close();
    });
    final row = await p.social(target);
    expect(row?.relationship, 'none');
    expect(row?.chatTargetRef, 'd' * 32);
    expect(h.requests.where((r) => r.name == 'friends.execute'), isEmpty);
  });
  test('closing a profile reader cancels only its pending request', () async {
    final h = CommunityHarness(
      legacy: true,
      capabilities: ['users.interaction'],
      holdNames: {'users.profile'},
      responses: {'users.profile': visitorPayload},
    );
    final first = BridgeUserInteraction(h.session),
        second = BridgeUserInteraction(h.session);
    addTearDown(h.close);
    final abandoned = first.profile(target);
    await h.readArrived.future;
    await first.close();
    expect(
      (await abandoned).availability,
      PersonalProfileAvailability.unavailable,
    );
    expect(h.requests.where((r) => r.name == 'bridge.cancel').length, 1);
    final active = second.profile(target);
    await Future<void>.delayed(Duration.zero);
    await h.reply(h.requests.lastWhere((r) => r.name == 'users.profile'));
    expect((await active).callSign, 'Visitor Pilot');
    expect(h.requests.where((r) => r.name == 'bridge.cancel').length, 1);
    await second.close();
  });
  test(
    'generic profile rejects a reply after account generation changes',
    () async {
      final h = CommunityHarness(
        legacy: true,
        capabilities: ['users.interaction'],
        holdNames: {'users.profile'},
        responses: {'users.profile': visitorPayload},
      );
      final p = BridgeUserInteraction(h.session);
      addTearDown(() async {
        await p.close();
        await h.close();
      });
      final read = p.profile(target);
      await h.readArrived.future;
      await h.connection.send(
        const BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'event',
          name: 'account.changed',
          sessionGeneration: 5,
          sequence: 1,
          payload: {'schemaVersion': 1},
        ),
      );
      await h.reply(h.requests.last);
      expect(
        (await read).availability,
        PersonalProfileAvailability.unavailable,
      );
    },
  );
}
