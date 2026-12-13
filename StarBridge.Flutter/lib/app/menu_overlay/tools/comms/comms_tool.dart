import 'package:flutter/material.dart';

import '../../../../design_system/interaction/starbridge_segmented_control.dart';

import '../../../../design_system/icons/icon_semantic.dart';
import '../../menu_bridge_workspace.dart';
import '../../menu_workspace_controller.dart';
import '../menu_tool_size_bounds.dart';
import '../../menu_bridge_panels.dart';
import '../../menu_comms_panel.dart';
import '../../menu_bridge_style.dart';
import '../../menu_overlay_locale.dart';
import '../menu_tool_descriptor.dart';

const _id = 'comms';
const commsTool = MenuToolDescriptor(
  id: _id,
  icon: MenuGlyph.chat,
  group: MenuToolGroup.social,
  keywords: ['tx', 'comms'],
  size: MenuToolSize.small,
  canOpen: _canOpen,
  minimumSize: Size(320, 180),
  // The channel list and chat history need two columns. Small is for grouping.
  boundsOverride: _commsBounds,
  build: _build,
  addedIn: '0.7.1',
  defaultPinned: true,
  inLegacyPreferences: true,
  windowIcon: StarBridgeIconSemantic.notifications,
);

bool _canOpen(MenuToolCapabilities capabilities) => true;
MenuPanelSpec _commsBounds(MenuToolCapabilities capabilities) =>
    capabilities.comms ? _liveCommsBounds() : _previewCommsBounds();
MenuPanelSpec _previewCommsBounds() => MenuPanelSpec(
  id: _id,
  initialBounds: const Rect.fromLTWH(408, 136, 460, 480),
  minimumSize: commsTool.minimumSize,
);
MenuPanelSpec _liveCommsBounds() => menuToolPanelSpec(
  id: _id,
  size: commsTool.size,
  minimumSize: commsTool.minimumSize,
  boundsOverride: (viewport) => Rect.fromLTWH(
    48,
    88,
    (viewport.width - 96).clamp(320.0, 980.0),
    (viewport.height - 176).clamp(240.0, 680.0),
  ),
);
Widget _build(BuildContext context, MenuBridgeWorkspace window) =>
    window.friends == null
    ? SingleChildScrollView(
        child: BridgeCommsPreview(
          embedded: true,
          onClose: () => window.controller.close(_id),
        ),
      )
    : window.comms != null && window.onCommsAction != null
    ? _CommsWithGroups(
        groups: window.relayPages['groups'],
        direct: MenuCommsPanel(
          active:
              window.controller.activeId == _id &&
              window.controller.panelsVisible,
          embedded: true,
          view: window.comms!,
          onClose: () => window.controller.close(_id),
          onAction: window.onCommsAction!,
          onCompose: window.onCommsCompose,
          disconnected: window.commsDisconnected,
          onProfile: window.onProfile == null
              ? null
              : (key) => window.onProfile!(_id, key),
        ),
      )
    : BridgePlate(
        framed: false,
        child: BridgeCaption(
          menuText(context, 'menu.overlay.comms.notConnected'),
        ),
      );

/// C7 (D433): 私信 / 群. The groups side is the client's group list and chat
/// on the page relay; without the relay only private messages show.
class _CommsWithGroups extends StatefulWidget {
  const _CommsWithGroups({required this.groups, required this.direct});
  final Widget Function()? groups;
  final Widget direct;

  @override
  State<_CommsWithGroups> createState() => _CommsWithGroupsState();
}

class _CommsWithGroupsState extends State<_CommsWithGroups> {
  bool _groups = false;

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    if (groups == null) return widget.direct;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: StarBridgeSegmentedControl<bool>(
              controlKey: const Key('menu-comms-kind'),
              segments: [
                StarBridgeSegment(
                  value: false,
                  label: menuText(context, 'menu.overlay.comms.tabDirect'),
                ),
                StarBridgeSegment(
                  value: true,
                  label: menuText(context, 'menu.overlay.comms.tabGroups'),
                ),
              ],
              value: _groups,
              onChanged: (value) => setState(() => _groups = value),
            ),
          ),
        ),
        Expanded(child: _groups ? groups() : widget.direct),
      ],
    );
  }
}
