import 'dart:ui';

import 'menu_workspace_controller.dart';
import 'tools/menu_tool_descriptor.dart';
import 'tools/menu_tool_size_bounds.dart';
import 'tools/menu_tools.dart';

List<MenuPanelSpec> menuBridgePanelSpecs({
  required bool hasHangar,
  required bool hasLocalTools,
  required Iterable<String> profileIds,
  bool hasFeatures = false,
  bool hasComms = false,
  Set<String> relayPages = const {},
}) {
  final capabilities = MenuToolCapabilities(
    features: hasFeatures,
    localTools: hasLocalTools,
    hangar: hasHangar,
    comms: hasComms,
    relayPages: relayPages,
  );
  return [
    for (final tool in menuTools)
      if (tool.canOpen(capabilities)) tool.initialBounds(capabilities),
    if (hasLocalTools)
      menuToolPanelSpec(
        id: 'settings',
        size: MenuToolSize.medium,
        minimumSize: const Size(320, 200),
      ),
    for (final id in profileIds)
      MenuPanelSpec(
        id: id,
        initialBounds: const Rect.fromLTWH(108, 132, 900, 620),
        minimumSize: const Size(360, 240),
      ),
  ];
}
