import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_text_context_menu.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

/// Context menu step 6, R1 P2-1: the friends window shows the overlay's
/// friends panel, so its two text fields (filter, account search) take the
/// shared text menu there; inside the in-game overlay, whose root turns the
/// shared menu off, they keep Flutter's own menu (plan 3.5, D112).
void main() {
  for (final (field, interactive) in [
    ('menu-friends-filter', false),
    ('friends-account-search', true),
  ]) {
    for (final overlay in [false, true]) {
      testWidgets(
        '$field: ${overlay ? 'overlay keeps Flutter\'s menu' : 'friends window shows the shared menu'}',
        (t) async {
          Widget panel = SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: MenuFriendsPanel(
                embedded: true,
                onClose: () {},
                onAction: (_, _, _) {},
                view: MenuFriendsView(
                  'ready',
                  interactive: interactive,
                  rows: const [
                    (
                      key: 'f1',
                      name: 'Fixture',
                      avatar: null,
                      presence: 'online',
                    ),
                  ],
                ),
              ),
            ),
          );
          if (overlay) {
            panel = StarBridgeTextMenuScope(enabled: false, child: panel);
          }
          await t.pumpWidget(
            scopedApp(Center(child: panel), InteractionSuite.standard),
          );
          await t.pumpAndSettle();
          final box = find.byKey(ValueKey(field));
          expect(box, findsOneWidget);
          await t.tap(box);
          await t.pumpAndSettle();
          final gesture = await t.startGesture(
            t.getCenter(box),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await gesture.up();
          await t.pumpAndSettle();
          expect(
            find.byKey(const Key('starbridge-text-menu')),
            overlay ? findsNothing : findsOneWidget,
          );
          expect(
            find.byType(AdaptiveTextSelectionToolbar),
            overlay ? findsOneWidget : findsNothing,
          );
        },
      );
    }
  }
}
