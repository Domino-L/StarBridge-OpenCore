import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_avatar_actions.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friend_row.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';

BridgeMenuAction _trigger(WidgetTester t, Finder area) =>
    t.widget<BridgeMenuAction>(
      find.descendant(of: area, matching: find.byType(BridgeMenuAction)).first,
    );

void main() {
  for (final inWindow in [true, false]) {
    final name = find.byKey(const ValueKey('friend-open-f1'));
    final avatar = find.byType(MenuAvatarActions);
    final chat = find.byKey(const ValueKey('friend-chat-f1'));
    final profile = find.byKey(const ValueKey('friend-menu-profile-f1'));

    Future<void> pump(
      WidgetTester t, {
      required List<String> chats,
      required List<String> profiles,
      bool profileAvailable = true,
      bool kept = false,
    }) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: MenuFriendRow(
              inWindow: inWindow,
              row: const (
                key: 'f1',
                name: 'Pilot',
                presence: 'online',
                avatar: null,
              ),
              view: MenuFriendsView(
                'ready',
                scope: 'fixture',
                chatKeys: const {'f1'},
                gameIds: const {'f1': 'pilot-id'},
                kept: kept ? const {'f1'} : const {},
              ),
              onChat: chats.add,
              onProfile: profileAvailable ? profiles.add : null,
            ),
          ),
        ),
      ),
    );

    testWidgets(
      'window=$inWindow identity opens the same menu as right-click',
      (t) async {
        final chats = <String>[], profiles = <String>[];
        await pump(t, chats: chats, profiles: profiles);
        await t.pumpAndSettle();
        final trigger = t.widget<BridgeMenuAction>(name);
        expect(trigger.label, 'Pilot 的更多操作');
        // ID and status belong to the same name trigger.
        final status = find
            .descendant(
              of: find.byKey(const ValueKey('friend-shared-details-f1')),
              matching: find.byType(Text),
            )
            .last;
        for (final hit in [find.textContaining('pilot-id'), status]) {
          await t.tap(hit);
          await t.pumpAndSettle();
          expect(chat, findsOneWidget);
          expect(profile, findsOneWidget);
          expect(chats, isEmpty);
          expect(profiles, isEmpty);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(trigger.focusNode!.hasPrimaryFocus, isTrue);
        }
        await t.tap(name);
        await t.pumpAndSettle();
        expect(chats, isEmpty);
        await t.tap(chat);
        await t.pumpAndSettle();
        expect(chats, ['f1']);
        expect(profiles, isEmpty);
        await t.tap(name, buttons: kSecondaryButton);
        await t.pumpAndSettle();
        expect(chat, findsOneWidget);
        expect(profile, findsOneWidget);
        await t.tap(profile);
        await t.pumpAndSettle();
        expect(profiles, ['f1']);
        await t.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'window=$inWindow Enter/Space menus return to name; avatar is separate',
      (t) async {
        final chats = <String>[], profiles = <String>[];
        await pump(t, chats: chats, profiles: profiles);
        await t.pumpAndSettle();
        final nameFocus = t.widget<BridgeMenuAction>(name).focusNode!;
        final avatarFocus = _trigger(t, avatar).focusNode!;
        final nameRect = t.getRect(name), avatarRect = t.getRect(avatar);
        expect(nameRect.top, avatarRect.top);
        expect(nameRect.bottom, avatarRect.bottom);
        expect(avatarRect.right, lessThan(nameRect.left));
        avatarFocus.requestFocus();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        expect(nameFocus.hasPrimaryFocus, isTrue);
        for (final key in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.space,
        ]) {
          await t.sendKeyEvent(key);
          await t.pumpAndSettle();
          expect(chat, findsOneWidget);
          expect(chats, isEmpty);
          expect(profiles, isEmpty);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(nameFocus.hasPrimaryFocus, isTrue);
        }
        await t.tap(avatar);
        await t.pumpAndSettle();
        expect(profiles, ['f1']);
        expect(chats, isEmpty);
        expect(chat, findsNothing);
        await t.pumpWidget(const SizedBox());
      },
    );

    for (final kept in [false, true]) {
      testWidgets('window=$inWindow unavailable avatar is inert (kept=$kept)', (
        t,
      ) async {
        final chats = <String>[], profiles = <String>[];
        await pump(
          t,
          chats: chats,
          profiles: profiles,
          kept: kept,
          profileAvailable: kept,
        );
        await t.pumpAndSettle();
        expect(_trigger(t, avatar).onPressed, isNull);
        await t.tap(avatar);
        await t.pumpAndSettle();
        expect(profiles, isEmpty);
        expect(chats, isEmpty);
        expect(chat, findsNothing);
        final detectors = find.descendant(
          of: avatar,
          matching: find.byType(FocusableActionDetector),
        );
        for (final detector in t.widgetList<FocusableActionDetector>(
          detectors,
        )) {
          expect(detector.enabled, isFalse);
          expect(detector.mouseCursor, SystemMouseCursors.basic);
        }
        // Losing primary activation must not remove its existing right-click menu.
        await t.tap(avatar, buttons: kSecondaryButton);
        await t.pumpAndSettle();
        expect(chat, findsOneWidget);
        expect(profile, findsNothing);
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
