import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_scroll_behavior.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_backdrop.dart';
import 'package:starbridge_flutter/shared/profile_card_header.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'user_interaction_test.dart' show WallpaperMenuPort;

/// The card picture reaches both inner edges of the card. Runs as Windows
/// with the app's scroll behaviour: only desktop adds a scrollbar lane.
void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets('mini card picture and inner edges line up ($suite)', (
      t,
    ) async {
      final port = WallpaperMenuPort();
      addTearDown(port.changes.close);
      await t.pumpWidget(
        scopedApp(
          ScrollConfiguration(
            behavior: const StarBridgeScrollBehavior(),
            child: UserInteractionScope(
              navigation: UserPageNavigation(),
              port: port,
              child: Overlay.wrap(
                child: const Center(
                  child: UserAvatarMenu(
                    name: 'Me',
                    isSelf: true,
                    child: SizedBox(width: 48, height: 48),
                  ),
                ),
              ),
            ),
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
      await t.pumpAndSettle();
      final header = find.byType(ProfileCardHeader);
      final card = t.getRect(
        find.ancestor(of: header, matching: find.byType(Material)).first,
      );
      final picture = t.getRect(find.byType(PersonalProfileWallpaperBackdrop));
      final row = t.getRect(
        find.byKey(const ValueKey<Object>('avatar-view-profile')),
      );
      expect(picture.left - card.left, 4);
      expect(card.right - picture.right, 4);
      expect((row.left, row.right), (picture.left, picture.right));
      await t.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('in-game popups keep the fixed scrollbar lane', (t) async {
    await t.pumpWidget(
      scopedApp(
        const ScrollConfiguration(
          behavior: StarBridgeOverlayScrollBehavior(),
          child: Center(
            child: SizedBox(
              width: 200,
              height: 200,
              child: StarBridgeMenuScrollView(
                child: SizedBox(key: ValueKey('menu-body'), height: 40),
              ),
            ),
          ),
        ),
        InteractionSuite.values.first,
      ),
    );
    await t.pumpAndSettle();
    final view = t.getRect(find.byType(StarBridgeMenuScrollView));
    final body = t.getRect(find.byKey(const ValueKey('menu-body')));
    expect(view.right - body.right, greaterThan(body.left - view.left));
    await t.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
