import 'package:flutter/widgets.dart';

import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_exec_hangar_window.dart';
import '../menu_tool_descriptor.dart';

const _id = 'execHangar';
const execHangarTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.ship,
  group: MenuToolGroup.gameTools,
  keywords: ['xzjk', 'hangar'],
  size: MenuToolSize.medium,
  canOpen: _canOpen,
  minimumSize: Size(320, 240),
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
  windowTitleKey: 'execHangar.title',
);

bool _canOpen(MenuToolCapabilities capabilities) => capabilities.hangar;
Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    MenuExecHangarWindow(
      port: window.hangar!,
      active: window.controller.panelsVisible,
      initial: window.hangarInitial,
      onSnapshot: window.onHangarSnapshot,
      pinned: window.hangarPinned,
      onPinned: window.onHangarPinned,
      onSettings: window.onHangarSettings,
    );
