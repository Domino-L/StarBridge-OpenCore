import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_row.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3ap_flows_test.dart'
    show Avatar, actorTarget;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

/// D554 / D565 (12-03): a primary click on a name or avatar opens the profile;
/// right-click / Shift+F10 keep the menu; no profile → the menu with a reason.
void main() {
  Finder anchor([Finder? within]) {
    final row = find.byWidgetPredicate(
      (w) =>
          w is StarBridgeActionRow &&
          w.controlKey == const Key('user-avatar-menu-anchor'),
    );
    return within == null
        ? row.first
        : find.descendant(of: within, matching: row).first;
  }

  Widget host(Widget child, {Avatar? port}) => scopedApp(
    UserInteractionScope(
      port: port ?? Avatar(),
      navigation: UserPageNavigation(),
      child: Align(alignment: Alignment.topLeft, child: child),
    ),
    InteractionSuite.standard,
  );

  testWidgets('primary click and Enter open the profile without a menu', (
    t,
  ) async {
    var profiles = 0;
    await t.pumpWidget(
      host(
        UserAvatarMenu(
          name: 'Peer',
          target: actorTarget,
          onViewProfile: () => profiles++,
          child: const SizedBox(width: 48, height: 48),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(anchor());
    await t.pumpAndSettle();
    expect(profiles, 1);
    expect(find.text('查看资料'), findsNothing);
    t.widget<StarBridgeActionRow>(anchor()).focusNode!.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(profiles, 2);
    expect(find.text('查看资料'), findsNothing);
  });

  testWidgets('right-click and Shift+F10 open the original menu', (t) async {
    var profiles = 0;
    await t.pumpWidget(
      host(
        UserAvatarMenu(
          name: 'Peer',
          target: actorTarget,
          onViewProfile: () => profiles++,
          child: const SizedBox(width: 48, height: 48),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(anchor(), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('查看资料'), findsOneWidget);
    expect(profiles, 0);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('查看资料'), findsNothing);
    t.widget<StarBridgeActionRow>(anchor()).focusNode!.requestFocus();
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await t.pumpAndSettle();
    expect(find.text('查看资料'), findsOneWidget);
    expect(profiles, 0);
  });

  testWidgets('a disabled profile opens the menu with its reason', (t) async {
    await t.pumpWidget(
      host(
        const UserAvatarMenu(
          name: 'Peer',
          target: actorTarget,
          profileDisabledReason: '对方未公开资料',
          child: SizedBox(width: 48, height: 48),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(anchor());
    await t.pumpAndSettle();
    expect(find.text('查看资料'), findsOneWidget);
    expect(find.textContaining('对方未公开资料'), findsWidgets);
  });

  testWidgets('a chat sender name opens the same profile as its avatar', (
    t,
  ) async {
    var profiles = 0;
    Widget bubble({required bool incoming, UserTarget? target}) => host(
      SizedBox(
        width: 600,
        child: ChatMessageBubble(
          sender: 'Peer',
          time: '10:00',
          incoming: incoming,
          userTarget: target,
          onViewProfile: target == null ? null : () => profiles++,
          child: const Text('hello'),
        ),
      ),
    );
    await t.pumpWidget(bubble(incoming: true, target: actorTarget));
    await t.pumpAndSettle();
    final name = find.byKey(const ValueKey('chat-sender-name-link'));
    expect(name, findsOneWidget);
    await t.tap(anchor(name));
    await t.pumpAndSettle();
    expect(profiles, 1);
    await t.pumpWidget(bubble(incoming: true));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-sender-name-link')), findsNothing);
  });

  testWidgets('inside a row menu: right-click on the avatar opens only its own '
      'menu, the row keeps right-click elsewhere and the keyboard keys', (
    t,
  ) async {
    var rowOpened = 0;
    await t.pumpWidget(
      host(
        StarBridgeMenuAnchor(
          contextMenu: true,
          semanticLabel: 'row menu',
          onOpen: () => rowOpened++,
          entries: [
            StarBridgeMenuEntry(
              id: 'row-copy',
              label: 'Row copy',
              child: const Text('Row copy'),
              onActivate: (_) {},
            ),
          ],
          builder: (context, controller, focus, toggle) =>
              StarBridgeContextRegion(
                focusNode: focus,
                toggle: toggle,
                child: SizedBox(
                  width: 400,
                  height: 64,
                  child: Row(
                    children: [
                      UserAvatarMenu(
                        name: 'Peer',
                        target: actorTarget,
                        onViewProfile: () {},
                        child: const SizedBox(width: 48, height: 48),
                      ),
                      const Expanded(child: Text('Peer row')),
                    ],
                  ),
                ),
              ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(anchor(), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('查看资料'), findsOneWidget);
    expect(find.text('Row copy'), findsNothing);
    expect(rowOpened, 0);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tap(find.text('Peer row'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Row copy'), findsOneWidget);
    expect(find.text('查看资料'), findsNothing);
  });
}
