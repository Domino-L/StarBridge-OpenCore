import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_controls.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_field_frame.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final interactive in [false, true]) {
      testWidgets(
        '$suite interactive=$interactive real menu query has one native editor and one frame',
        (t) async {
          try {
            await t.pumpWidget(
              scopedApp(
                SizedBox(
                  width: 400,
                  child: interactive
                      ? MenuFriendsControls(
                          view: const MenuFriendsView(
                            'ready',
                            interactive: true,
                          ),
                          onAction: (_, _, _) {},
                        )
                      : MenuFriendsPanel(
                          view: const MenuFriendsView('ready'),
                          onClose: () {},
                        ),
                ),
                suite,
              ),
            );
            await t.pumpAndSettle();
            final field = find.byKey(
              ValueKey(
                interactive ? 'friends-account-search' : 'menu-friends-filter',
              ),
            );
            expect(field, findsOneWidget);
            expect(
              find.ancestor(
                of: field,
                matching: find.byType(StarBridgeFieldFrame),
              ),
              findsOneWidget,
            );
            expect(find.byType(EditableText), findsOneWidget);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
          }
        },
      );
    }
  }
}
