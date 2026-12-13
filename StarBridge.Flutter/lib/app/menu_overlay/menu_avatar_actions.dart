import 'menu_overlay_locale.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show InteractionSource;

import 'menu_bridge_style.dart';
import 'menu_native_popup.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart'
    show StarBridgeContextMenuScope;
import '../../design_system/interaction/starbridge_tooltip.dart';
export 'menu_native_popup.dart' show StarBridgeMenuEntry;

/// The same profile-first avatar interaction as the client, with no account or
/// social command adapter installed in the secondary engine.
class MenuAvatarActions extends StatelessWidget {
  const MenuAvatarActions({
    super.key,
    required this.name,
    required this.child,
    this.onProfile,
    this.identity,
    this.actions = const [],
  });
  final String name;
  final Widget child;
  final VoidCallback? onProfile;
  final Object? identity;
  final List<StarBridgeMenuEntry> actions;

  // An unavailable portrait inside a selectable row must not activate the row.
  Widget _inactivePortrait() => MouseRegion(
    cursor: SystemMouseCursors.basic,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () {},
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => onProfile == null && actions.isEmpty
      ? _inactivePortrait()
      : MenuNativePopup(
          contextMenu: true,
          identity: identity,
          label: menuText(context, 'menu.overlay.window.avatarMenu', {
            'name': name,
          }),
          style: const MenuStyle(
            maximumSize: WidgetStatePropertyAll(Size(300, 400)),
          ),
          header: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
              Divider(height: 1, color: MenuBridgeColors.of(context).divider),
            ],
          ),
          entries: [
            if (onProfile != null)
              StarBridgeMenuEntry(
                id: 'avatar-profile',
                label: menuText(context, 'menu.overlay.window.viewProfile'),
                onActivate: (_) => onProfile!(),
                child: Text(
                  menuText(context, 'menu.overlay.window.viewProfile'),
                ),
              ),
            ...actions,
          ],
          builder: (context, controller, focus, toggle) {
            final hasOuterMenu =
                StarBridgeContextMenuScope.maybeOf(context) != null;
            void openPointerMenu() => toggle(InteractionSource.pointer);
            void openKeyboardMenu() => toggle(InteractionSource.keyboard);

            final trigger = GestureDetector(
              behavior: HitTestBehavior.opaque,
              // Keep primary clicks off a containing conversation/member row.
              onTap: onProfile == null ? () {} : null,
              excludeFromSemantics: true,
              onSecondaryTap: hasOuterMenu ? null : openPointerMenu,
              onLongPress: openPointerMenu,
              child: BridgeMenuAction(
                focusNode: focus,
                label: menuText(context, 'menu.overlay.window.avatarMenu', {
                  'name': name,
                }),
                padding: EdgeInsets.zero,
                onPressed: onProfile,
                child: child,
              ),
            );
            final hintedTrigger = onProfile == null
                ? trigger
                : StarBridgeTooltip(
                    message: menuText(
                      context,
                      'menu.overlay.window.openProfileHint',
                    ),
                    child: trigger,
                  );
            // Primary activation opens only the profile. Context actions remain
            // available through right-click, long-press and the menu keys.
            final profile = onProfile;
            return CallbackShortcuts(
              bindings: {
                if (profile != null)
                  for (final key in const [
                    LogicalKeyboardKey.enter,
                    LogicalKeyboardKey.numpadEnter,
                    LogicalKeyboardKey.space,
                  ])
                    SingleActivator(key): () {
                      // A right-click menu still open with focus on the
                      // avatar: close it before the profile opens.
                      if (controller.isOpen) controller.close();
                      runStarBridgeSynchronousActivation(
                        InteractionSource.keyboard,
                        profile,
                      );
                    },
                if (!hasOuterMenu) ...{
                  const SingleActivator(LogicalKeyboardKey.f10, shift: true):
                      openKeyboardMenu,
                  const SingleActivator(LogicalKeyboardKey.contextMenu):
                      openKeyboardMenu,
                },
              },
              child: hintedTrigger,
            );
          },
        );
}
