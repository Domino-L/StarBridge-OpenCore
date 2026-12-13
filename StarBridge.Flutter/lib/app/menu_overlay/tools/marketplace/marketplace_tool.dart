import 'package:flutter/widgets.dart';

import '../../../../design_system/icons/icon_semantic.dart';
import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../menu_tool_descriptor.dart';

const _id = 'marketplace';
const marketplaceTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.market,
  group: MenuToolGroup.fleetTrade,
  keywords: ['jydt', 'marketplace'],
  size: MenuToolSize.large,
  canOpen: _canOpen,
  minimumSize: Size(900, 600),
  build: _build,
  addedIn: '0.7.3',
  defaultPinned: true,
  inLegacyPreferences: true,
  windowIcon: StarBridgeIconSemantic.marketplace,
  hideWhenUnavailable: true,
);

bool _canOpen(MenuToolCapabilities capabilities) =>
    capabilities.relayPages.contains(_id);
Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    window.relayPages[_id]!();
