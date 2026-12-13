import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../platform/window/native_viewport_visibility.dart';
import 'community_directory_models.dart';

/// The right-click menu of one joined organization in the sidebar (context
/// menus, batch 2): open / copy organization name / notification settings….
/// Existing actions only: quick mute and mark as read wait for Host support.
///
/// While the row can be opened, [row] receives the menu's focus node and
/// attaches it to the row's own focusable control: one Tab stop; the menu key
/// and Shift+F10 open the menu on the row and focus comes back to it. While it
/// cannot be opened (a write in progress) the row is not focusable, [row] gets
/// null and the menu is reachable by right-click only, as the row had no stop
/// before either.
class CommunityShortcutMenu extends StatelessWidget {
  const CommunityShortcutMenu({
    required this.community,
    required this.row,
    this.onOpen,
    this.onNotifications,
    super.key,
  });

  final CommunityCard community;
  final Widget Function(FocusNode? focus) row;

  /// The same opening as a left click; null while it cannot run.
  final ValueChanged<InteractionSource>? onOpen;

  /// Opens the organization on its own notification settings page.
  final ValueChanged<InteractionSource>? onNotifications;

  String _t(BuildContext context, String key) =>
      AppStrings.of(context).text('communities.sidebarMenu.$key');

  List<StarBridgeMenuEntry> _entries(BuildContext context) {
    final key = community.key;
    StarBridgeMenuEntry item(
      String id,
      String group,
      ValueChanged<InteractionSource>? run,
    ) => StarBridgeMenuEntry(
      id: id,
      controlKey: ValueKey('community-shortcut-menu-$id-$key'),
      label: _t(context, id),
      group: group,
      onActivate: run,
      child: Text(_t(context, id)),
    );
    final name = community.name.trim();
    return [
      item('open', 'primary', onOpen),
      if (name.isNotEmpty)
        item('copyName', 'info', (_) {
          unawaited(Clipboard.setData(ClipboardData(text: name)));
        }),
      if (onNotifications != null)
        item('notifications', 'settings', onNotifications),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // A display-only (cached) row stays a plain, unfocusable read-only row.
    if (community.displayOnly) return row(null);
    return NativeViewportMenu(
      builder: (leaseOpen, leaseClose) => StarBridgeMenuAnchor(
        contextMenu: true,
        closeOnWindowDeactivate: true,
        semanticLabel: _t(context, 'label'),
        onOpen: leaseOpen,
        onClose: leaseClose,
        entries: _entries(context),
        builder: (context, controller, focus, toggle) =>
            StarBridgeContextRegion(
              focusNode: focus,
              toggle: toggle,
              // Always the row's own stop: while it cannot be opened (a
              // write) it has none, as before, and keeps its element (R1
              // P3-1/P3-2).
              childOwnsFocus: true,
              child: row(onOpen != null ? focus : null),
            ),
      ),
    );
  }
}

/// Runs [action] with the menu item's input source, like a row activation.
ValueChanged<InteractionSource> communityShortcutMenuRun(
  Future<void> Function() action,
) =>
    (source) => unawaited(runStarBridgeActivation<void>(source, action));
