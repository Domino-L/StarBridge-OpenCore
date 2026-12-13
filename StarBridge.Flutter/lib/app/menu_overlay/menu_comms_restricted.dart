import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/styles/menu_bridge_palette.dart';
import 'menu_comms_view.dart';
import 'menu_overlay_locale.dart';
import 'menu_tool_page.dart';
import '../localization/app_strings.dart';

/// A restricted reason the user cannot fix by reading again in the game
/// (0.7.4 TODO 29): reauthorizing or signing in belongs to the main window.
bool menuRestrictedFinal(MenuCommsView view) => const {
  'expired',
  'notOpened',
  'signedOut',
  'notFound',
}.contains(view.reason);

/// The menu's short wording for each restricted reason (user preview 11-21:
/// grey while recovering, amber only when recovery really failed, and a
/// missing conversation in its own words).
class MenuCommsRestrictedReason extends StatelessWidget {
  const MenuCommsRestrictedReason(this.reason, {super.key});
  final String reason;

  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    String text(String key) => menuText(context, 'menu.overlay.comms.$key');
    switch (reason) {
      case 'confirming':
      case 'recovering':
        return Text(
          text('identity.recovering'),
          key: const ValueKey('menu-comms-identity-grey'),
          style: TextStyle(color: ink.muted),
        );
      case 'notFound':
        return Column(
          key: const ValueKey('menu-comms-not-found'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text('notFound'),
              style: TextStyle(color: ink.text, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(text('notFoundBody'), style: TextStyle(color: ink.muted)),
          ],
        );
      default:
        final amber = Text(
          text('identity.$reason'),
          key: ValueKey('menu-comms-identity-$reason'),
          style: TextStyle(color: ink.amber),
        );
        // Open the detached chat window; signed-out entries stay disabled.
        // Previews without a client opener offer no window action.
        final opener = MenuToolPageScope.of(context);
        if (opener == null ||
            !const {'expired', 'signedOut'}.contains(reason)) {
          return amber;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            amber,
            const SizedBox(height: 12),
            StarBridgeActionButton(
              controlKey: const ValueKey('menu-comms-open-client'),
              semanticLabel: reason == 'signedOut'
                  ? AppStrings.of(context)
                        .text('socialWindow.chatSignInRequired')
                  : AppStrings.of(context).text('socialWindow.chatTitle'),
              onActivate: reason == 'signedOut'
                  ? null
                  : (_) => unawaited(opener.openClientPage('openChatWindow')),
              child: Text(
                AppStrings.of(context).text(
                  reason == 'signedOut'
                      ? 'socialWindow.chatSignInRequired'
                      : 'socialWindow.chatTitle',
                ),
              ),
            ),
          ],
        );
    }
  }
}
