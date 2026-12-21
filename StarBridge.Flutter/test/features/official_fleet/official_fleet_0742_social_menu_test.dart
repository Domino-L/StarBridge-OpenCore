import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/chat_window_entry.dart';
import 'package:starbridge_flutter/features/common/bridge_user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_member_views.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;
import '../friends/user_interaction_test.dart' show MenuPort;
import 'official_fleet_shared_ships_test.dart' show Harness, ref;

class FleetMenuPort extends MenuPort implements OfficialFleetSocialEntry {
  FleetMenuPort({this.officialFleetSocialAvailable = true});
  @override
  final bool officialFleetSocialAvailable;
  int socialReads = 0;
  bool socialDenied = false;
  @override
  Future<FriendRow?> social(UserTarget target) async {
    socialReads++;
    if (socialDenied) throw StateError('Synthetic privacy denial');
    return super.social(target);
  }
}

OfficialFleetMember member({bool self = false}) => OfficialFleetMember(
  memberRef: 'a' * 64,
  callsign: 'Peer',
  gameId: '',
  officialRankName: null,
  officialRankValue: null,
  presence: OfficialFleetMemberPresence.invisible,
  server: const OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown),
  ship: const OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown),
  location: const OfficialFleetMemberField(
    OfficialFleetMemberFieldState.unknown,
  ),
  starBridgeConnected: true,
  identityState: OfficialFleetMemberIdentityState.starBridge,
  profileTargetRef: 'a' * 64,
  isSelf: self,
);

Future<void> openMenu(WidgetTester tester) async {
  await tester.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  setUpAll(loadFonts);
  for (final source in ['member', 'shipOwner']) {
    testWidgets('$source uses shared add command and independent chat window', (
      tester,
    ) async {
      final port = FleetMenuPort();
      addTearDown(port.changes.close);
      Harness? ships;
      UserTarget? owner;
      if (source == 'shipOwner') {
        await tester.runAsync(() async {
          ships = Harness();
          final page = await ships!.adapter.readShips(ref(9));
          owner = ships!.adapter.ownerTarget(ref(9), page.ships.single);
        });
        expect(owner?.source, 'officialFleet');
        addTearDown(() async {
          await tester.runAsync(ships!.close);
        });
      }
      var pages = 0;
      final windows = <OpenChatWindowIntent>[];
      await tester.pumpWidget(
        app(
          UserInteractionScope(
            navigation: UserPageNavigation()
              ..open = (_, _, _) async {
                pages++;
              },
            port: port,
            child: ChatWindowScope(
              openWindow: (intent) async {
                windows.add(intent);
              },
              child: Center(
                child: Builder(
                  builder: (context) => source == 'member'
                      ? officialFleetMemberEntry(
                          context,
                          member(),
                          sourceRef: 'officialFleet:7',
                        ).identity
                      : UserAvatarMenu(
                          name: 'Peer',
                          target: owner,
                          child: const SizedBox(width: 48, height: 48),
                        ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await openMenu(tester);
      final message = find.byKey(const ValueKey<Object>('avatar-send-message'));
      final add = find.byKey(const ValueKey<Object>(('avatar-social', 'send')));
      expect(tester.widget<MenuItemButton>(message).onPressed, isNotNull);
      expect(add, findsOneWidget);
      await tester.tap(message);
      await tester.pump();
      expect(windows.single.target?.ref, 'd' * 32);
      expect(pages, 0);
      await openMenu(tester);
      await tester.tap(add);
      await tester.pump();
      expect(port.lastAction, 'send');
      expect(port.lastRef, 'c' * 32);
      expect(port.writes, 1);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  for (final mode in [
    'blocked',
    'invisible',
    'privacy',
    'self',
    'oldHost',
    'market',
  ]) {
    testWidgets('fleet social menu preserves $mode rules', (tester) async {
      final port = FleetMenuPort(
        officialFleetSocialAvailable: mode != 'oldHost',
      );
      addTearDown(port.changes.close);
      if (mode == 'blocked') {
        port.row = FriendRow('Peer', '', 'blocked', DateTime.utc(2026));
      }
      if (mode == 'invisible') {
        port.row = FriendRow(
          'Peer',
          '',
          'friend',
          DateTime.utc(2026),
          chatTargetRef: 'd' * 32,
          shared: const {'presence': 'Invisible'},
        );
      }
      port.socialDenied = mode == 'privacy';
      await tester.pumpWidget(
        app(
          UserInteractionScope(
            navigation: UserPageNavigation()..open = (_, _, _) async {},
            port: port,
            child: Center(
              child: Builder(
                builder: (context) => mode == 'market'
                    ? UserAvatarMenu(
                        name: 'Peer',
                        target: UserTarget('market', 'a' * 32),
                        child: const SizedBox(width: 48, height: 48),
                      )
                    : officialFleetMemberEntry(
                        context,
                        member(self: mode == 'self'),
                        sourceRef: 'officialFleet:7',
                      ).identity,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await openMenu(tester);
      final message = find.byKey(const ValueKey<Object>('avatar-send-message'));
      final add = find.byKey(const ValueKey<Object>(('avatar-social', 'send')));
      expect(add, findsNothing);
      if (mode == 'invisible') {
        expect(tester.widget<MenuItemButton>(message).onPressed, isNotNull);
        expect(find.text('Invisible'), findsNothing);
      } else if (mode == 'blocked' || mode == 'privacy') {
        expect(tester.widget<MenuItemButton>(message).onPressed, isNull);
        final strings = AppStrings.of(tester.element(message));
        expect(
          find.text(
            strings.text(
              mode == 'privacy'
                  ? 'avatar.socialFailed'
                  : 'avatar.messageNeedsFriend',
            ),
          ),
          findsWidgets,
        );
      } else {
        expect(message, findsNothing);
        expect(port.socialReads, 0);
      }
      expect(port.writes, 0);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets(
    'old Host without the optional capability keeps social disabled',
    (tester) async {
      await tester.runAsync(() async {
        final ships = Harness();
        final port = BridgeUserInteraction(ships.session);
        expect(port.officialFleetSocialAvailable, isFalse);
        ships.session.acceptHostCapabilities([
          'users.interaction',
          'officialFleet.social',
        ]);
        expect(port.officialFleetSocialAvailable, isTrue);
        await port.close();
        await ships.close();
      });
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
