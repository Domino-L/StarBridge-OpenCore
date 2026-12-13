import 'package:flutter/widgets.dart';

import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_hud_quick_panel.dart';
import '../../menu_feature_view.dart';
import '../menu_tool_descriptor.dart';

const _id = 'hud';
const hudTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.overlay,
  group: MenuToolGroup.gameTools,
  keywords: ['xxfc', 'hud'],
  size: MenuToolSize.medium,
  canOpen: _canOpen,
  minimumSize: Size(320, 240),
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
);

bool _canOpen(MenuToolCapabilities capabilities) => capabilities.features;

/// Quick panel window: 640 wide, horizontally centred near the top on first
/// open. A moved or restored window keeps its own bounds.

Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    MenuHudQuickPanel(
      view: window.features[_id] ?? const MenuFeatureView('loading'),
      onAction: (key, value) => window.onFeatureAction!(_id, key, value),
    );
