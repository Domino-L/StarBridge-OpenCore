import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/own_profile_card.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_backdrop.dart';
import 'package:starbridge_flutter/shared/profile_card_header.dart';

import 'social_layout_test.dart' show app, loadFonts;
import 'user_interaction_test.dart' show WallpaperMenuPort;

/// One person, one look: your own mini card matches the top-bar menu.
void main() {
  setUpAll(loadFonts);

  Future<void> open(
    WidgetTester t,
    WallpaperMenuPort port,
    Widget menu, {
    OwnProfileCard? Function()? own,
    Listenable? changes,
  }) async {
    Widget child = UserInteractionScope(
      navigation: UserPageNavigation()..open = (_, _, _) async {},
      port: port,
      child: Center(child: menu),
    );
    if (own != null) {
      child = OwnProfileCardScope(
        changes: changes ?? const AlwaysStoppedAnimation(0),
        read: (_) => own(),
        child: child,
      );
    }
    await t.pumpWidget(app(child));
    await t.pumpAndSettle();
    await t.tap(find.byType(UserAvatarMenu), buttons: kSecondaryButton);
    await t.pumpAndSettle();
  }

  ProfileCardHeader header(WidgetTester t) =>
      t.widget(find.byType(ProfileCardHeader));
  String banner(WidgetTester t) => t
      .widget<PersonalProfileWallpaperBackdrop>(
        find.byType(PersonalProfileWallpaperBackdrop),
      )
      .wallpaperId;

  testWidgets('own card shows own picture, ID and presence, kept current', (
    t,
  ) async {
    final port = WallpaperMenuPort();
    addTearDown(port.changes.close);
    final changes = ValueNotifier(0);
    var status = 'online';
    await open(
      t,
      port,
      const UserAvatarMenu(
        name: 'Me',
        isSelf: true,
        includeSocialActions: false,
        // A caller's older picture: the account's own answer replaces it.
        avatarImageData: 'data:image/png;base64,AAAA',
        child: SizedBox(width: 48, height: 48),
      ),
      changes: changes,
      own: () => OwnProfileCard(
        handle: 'domino_CN',
        wallpaperId: 'formation-flight',
        presenceKey: 'presence.online',
        status: status,
        statusTone: status == 'online' ? null : const Color(0xFFFF0000),
      ),
    );
    expect(header(t).handle, 'domino_CN');
    expect(header(t).presenceKey, 'presence.online');
    expect(header(t).status, 'online');
    expect(header(t).avatarImageData, isNull);
    expect(header(t).statusTone, isNull);
    expect(banner(t), 'formation-flight');
    expect(port.profileReads, 0);
    status = 'away';
    changes.value++;
    await t.pumpAndSettle();
    expect(header(t).status, 'away');
    expect(header(t).statusTone, const Color(0xFFFF0000));
    await t.pumpWidget(const SizedBox());
  });
}
