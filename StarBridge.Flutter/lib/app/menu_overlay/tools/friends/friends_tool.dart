import 'package:flutter/material.dart';

import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_bridge_panels.dart';
import '../../menu_friends_view.dart';
import '../menu_tool_descriptor.dart';

const _id = 'friends';
const friendsTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.friends,
  group: MenuToolGroup.social,
  keywords: ['hy', 'friends'],
  size: MenuToolSize.small,
  canOpen: _canOpen,
  minimumSize: Size(300, 180),
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
);

bool _canOpen(MenuToolCapabilities capabilities) => true;
Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    window.friends == null
    ? SingleChildScrollView(
        key: const ValueKey('menu-scroll-friends'),
        child: BridgeFriendsPreview(
          embedded: true,
          onClose: () => window.controller.close(_id),
        ),
      )
    : MenuFriendsPanel(
        sort: window.localTools?.social.friendSort ?? 'onlineFirst',
        onAction: window.onFriendsAction,
        onChat: window.onCommsAction == null
            ? null
            : (key) {
                window.controller.open('comms');
                window.onCommsAction!('friend', key);
              },
        embedded: true,
        // The same compact roster as the top-bar friends window (P4 plan).
        compact: true,
        view: window.friends!,
        onClose: () => window.controller.close(_id),
        onProfile: window.onProfile == null
            ? null
            : (key) => window.onProfile!(_id, key),
      );
