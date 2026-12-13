import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_avatar.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_identity_header.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_steam_header.dart';
import 'package:starbridge_flutter/shared/profile_card_header.dart';
import 'package:starbridge_flutter/shared/embedded_avatar.dart';

import '../../design_system/interaction/interaction_batch3at_test.dart'
    show projection;
import 'profile_polish_regression_test.dart' show app;

class _Port extends Fake implements UserInteractionPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
}

void main() {
  for (final steam in [false, true]) {
    for (final self in [false, true]) {
      testWidgets('owner avatar is inert (steam=$steam, self=$self)', (
        t,
      ) async {
        t.view.physicalSize = const Size(1440, 1000);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        var navigations = 0;
        final before = FocusNode(), after = FocusNode();
        final navigation = UserPageNavigation()
          ..open = (_, _, _) async {
            navigations++;
          }
          ..openSelf = (_) async {
            navigations++;
          };
        final header = steam
            ? PersonalProfileSteamHeader(projection: projection(), isSelf: self)
            : PersonalProfileIdentityHeader(
                projection: projection(),
                isSelf: self,
              );
        await t.pumpWidget(
          app(
            UserInteractionScope(
              navigation: navigation,
              port: _Port(),
              child: UserProfileTargetScope(
                target: const UserTarget('friend', 'fixture'),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      TextButton(
                        focusNode: before,
                        onPressed: () {},
                        child: const Text('Before'),
                      ),
                      header,
                      TextButton(
                        focusNode: after,
                        onPressed: () {},
                        child: const Text('After'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final avatar = find.byType(PersonalProfileAvatar);
        expect(avatar, findsOneWidget);
        expect(
          find.ancestor(of: avatar, matching: find.byType(UserAvatarMenu)),
          findsNothing,
        );
        await t.tap(avatar);
        await t.pumpAndSettle();
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(t.getCenter(avatar));
        await t.pump();
        expect(navigations, 0);
        expect(find.byType(MenuAnchor), findsNothing);
        // Neither header has an avatar action or an extra avatar Tab stop.
        before.requestFocus();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        expect(after.hasPrimaryFocus, isTrue);
        await mouse.removePointer();
        await t.pumpWidget(const SizedBox());
        before.dispose();
        after.dispose();
      });
    }
  }

  for (final size in ProfileCardHeaderSize.values) {
    testWidgets('profile card portrait has no navigation control ($size)', (
      t,
    ) async {
      await t.pumpWidget(
        app(
          SingleChildScrollView(
            child: ProfileCardHeader(
              name: 'Fixture',
              size: size,
              banner: const SizedBox(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final header = find.byType(ProfileCardHeader);
      await t.tap(
        find.descendant(of: header, matching: find.byType(EmbeddedAvatar)),
      );
      await t.pumpAndSettle();
      expect(
        find.descendant(of: header, matching: find.byType(GestureDetector)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: header,
          matching: find.byType(FocusableActionDetector),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: header, matching: find.byType(MouseRegion)),
        findsNothing,
      );
      expect(find.byType(UserAvatarMenu), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }
}
