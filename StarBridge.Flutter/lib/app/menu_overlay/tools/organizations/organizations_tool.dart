import 'package:flutter/widgets.dart';

import '../../../../design_system/icons/menu_bridge_glyph.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_workspace_controller.dart';
import '../menu_tool_size_bounds.dart';
import '../../menu_organizations_panel.dart';
import '../../menu_feature_view.dart';
import '../menu_tool_descriptor.dart';

const _id = 'organizations';
const organizationsTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.group,
  group: MenuToolGroup.social,
  keywords: ['zz', 'organizations'],
  size: MenuToolSize.large,
  canOpen: _canOpen,
  minimumSize: Size(900, 600),
  // The relayed page shows member names from 1400 px (10-30 decision).
  // The legacy panel uses the medium tier when the page relay is unavailable.
  boundsOverride: _organizationBounds,
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
);

bool _canOpen(MenuToolCapabilities capabilities) => capabilities.features;
MenuPanelSpec _organizationBounds(MenuToolCapabilities capabilities) {
  final relayed = capabilities.relayPages.contains(_id);
  return menuToolPanelSpec(
    id: _id,
    size: relayed ? organizationsTool.size : MenuToolSize.medium,
    minimumSize: relayed ? organizationsTool.minimumSize : const Size(320, 200),
    boundsOverride: relayed ? _initialClientOrganizationBounds : null,
  );
}

Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    window.relayPages[_id]?.call() ??
    MenuOrganizationsPanel(
      active:
          window.controller.activeId == _id && window.controller.panelsVisible,
      view: window.features[_id] ?? const MenuFeatureView('loading'),
      onProfile: window.onProfile == null
          ? null
          : (key) => window.onProfile!(_id, key),
      onAction: (key, value) => window.onFeatureAction!(_id, key, value),
    );

/// The client's organization page (10-30 layout: 1460×800, names from 1400).
Rect _initialClientOrganizationBounds(Size viewport) {
  final width = (viewport.width - 48).clamp(900.0, 1460.0);
  final height = (viewport.height - 120).clamp(600.0, 800.0);
  // Initial placement only: never clamp a restored or manually moved window.
  return Rect.fromLTWH(
    (viewport.width - width) / 2,
    (viewport.height - height) / 2,
    width,
    height,
  );
}
