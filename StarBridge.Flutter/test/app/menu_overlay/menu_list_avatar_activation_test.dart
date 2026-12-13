import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_avatar_actions.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_channel_panel.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_inline_avatar.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organizations_panel.dart';

import '../../features/friends/social_layout_test.dart' show app, size;
import 'menu_organizations_test.dart' show fixture;
import 'menu_comms_channels_test.dart' show channel;

void main() {
  // Organizations and the main fleet share this member/owner presentation.
  for (final tab in ['members', 'ships']) {
    testWidgets('$tab avatar opens the trusted profile without a row command', (
      t,
    ) async {
      size(t, const Size(1400, 1000));
      final profiles = <String>[], actions = <String>[];
      await t.pumpWidget(
        app(
          MenuOrganizationsPanel(
            view: MenuFeatureView.parse(fixture(tab: tab)),
            onProfile: profiles.add,
            onAction: (key, value) => actions.add('$key/$value'),
          ),
        ),
      );
      await t.pumpAndSettle();
      final avatar = find.descendant(
        of: find.byType(MenuAvatarActions).first,
        matching: find.byType(MenuInlineAvatar),
      );
      await t.tap(avatar);
      await t.pumpAndSettle();
      expect(profiles, ['om1']);
      expect(actions, isEmpty);
      expect(find.text('查看个人页面'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final enabled in [false, true]) {
    testWidgets('channel portraits open profiles only (enabled=$enabled)', (
      t,
    ) async {
      size(t, const Size(1400, 1000));
      final data = channel();
      (data['chat'] as Map)['profiles'] = {'0': 'om1', '1': 'om2'};
      final profiles = <String>[], actions = <String>[];
      await t.pumpWidget(
        app(
          MenuChannelPanel(
            view: MenuFeatureView.parse(data),
            active: false,
            embeddedOrganization: true,
            onProfile: enabled ? profiles.add : null,
            onAction: (key, value) => actions.add('$key/$value'),
          ),
        ),
      );
      await t.pumpAndSettle();
      final avatars = find.byType(MenuInlineAvatar);
      expect(avatars, findsNWidgets(2));
      // The reverse message list visits fixture index 1 before index 0.
      for (var i = 0; i < 2; i++) {
        await t.tap(avatars.at(i));
        await t.pumpAndSettle();
      }
      expect(profiles, enabled ? ['om2', 'om1'] : isEmpty);
      expect(actions, isEmpty);
      expect(find.text('查看个人页面'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }
}
