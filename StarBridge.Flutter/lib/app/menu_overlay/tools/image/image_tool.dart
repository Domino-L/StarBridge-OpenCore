import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_local_tools.dart';
import '../menu_tool_descriptor.dart';

const _id = 'image';
const imageTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.image,
  group: MenuToolGroup.desktopTools,
  keywords: ['ckt', 'image'],
  size: MenuToolSize.medium,
  canOpen: _canOpen,
  minimumSize: Size(320, 200),
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
  chromeHidden: _chromeHidden,
);

bool _canOpen(MenuToolCapabilities capabilities) => capabilities.localTools;
Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    MenuImageTool(tools: window.localTools!, workspace: window.controller);

ValueListenable<bool> _chromeHidden(MenuBridgeWorkspace window) =>
    window.localTools!.referenceChromeHidden;
