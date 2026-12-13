import 'package:flutter/widgets.dart';

import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_rooms_panel.dart';
import '../../menu_core_rooms_notice.dart';
import '../../menu_feature_view.dart';
import '../menu_tool_descriptor.dart';
import '../menu_tool_size_bounds.dart';
import '../../menu_workspace_controller.dart';

const _id = 'rooms';
const roomsTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.room,
  group: MenuToolGroup.social,
  keywords: ['fj', 'rooms'],
  size: MenuToolSize.medium,
  canOpen: _canOpen,
  minimumSize: Size(320, 200),
  // C6: the client's rooms page needs the room the fleet page has.
  boundsOverride: _roomsBounds,
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
);

bool _canOpen(MenuToolCapabilities capabilities) => capabilities.features;
MenuPanelSpec _roomsBounds(MenuToolCapabilities capabilities) {
  final relayed = capabilities.relayPages.contains(_id);
  return menuToolPanelSpec(
    id: _id,
    size: relayed ? MenuToolSize.large : roomsTool.size,
    minimumSize: relayed ? const Size(900, 600) : roomsTool.minimumSize,
  );
}

Widget _build(BuildContext context, MenuBridgeWorkspace window) {
  final view = window.features[_id] ?? const MenuFeatureView('loading');
  // C6: with SCM Core groups and rooms, the client's own page (relayed);
  // without the page relay, the note that they are in the main window.
  if (isMenuCoreRoomsNotice(view)) {
    return window.relayPages[_id]?.call() ??
        MenuCoreRoomsNoticePanel(view: view);
  }
  return MenuRoomsPanel(
    showRoomCode: window.localTools?.display.roomCodeVisible ?? true,
    view: view,
    active:
        window.controller.activeId == _id && window.controller.panelsVisible,
    onAction: (key, value) => window.onFeatureAction!(_id, key, value),
  );
}
