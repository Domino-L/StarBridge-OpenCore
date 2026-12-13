import 'package:flutter/widgets.dart';

import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_local_tools.dart';
import '../menu_tool_descriptor.dart';

const _id = 'screenshot';
const screenshotTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.camera,
  group: MenuToolGroup.desktopTools,
  keywords: ['qpjp', 'screenshot'],
  size: MenuToolSize.medium,
  canOpen: _canOpen,
  minimumSize: Size(320, 200),
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
);

bool _canOpen(MenuToolCapabilities capabilities) => capabilities.localTools;
Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    MenuImageTool(tools: window.localTools!, capture: true);
