import 'package:flutter/material.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_panel_specs.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_workspace.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_workspace_controller.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/interaction/panel_dialog_scope.dart';
import 'package:starbridge_flutter/design_system/surfaces/light_visual_text.dart';

Widget menuActivityOverlay(
  Widget page,
  MenuWorkspaceController controller,
  GlobalKey<NavigatorState> navigator,
) => LightVisualsFlag(
  light: true,
  child: MenuOverlayWorkspace(
    controller: controller,
    bridgeStyle: true,
    closeLabel: '关',
    moveLabel: '移动',
    resizeLabel: '调整大小',
    panels: [
      MenuPanelContent(
        id: 'officialFleet',
        title: '主舰队',
        icon: StarBridgeIconSemantic.values.first,
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) => MediaQuery(
            data: MediaQuery.of(context).copyWith(size: box.biggest),
            child: PanelDialogScope(
              child: Navigator(
                key: navigator,
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => Scaffold(body: page),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  ),
);

MenuWorkspaceController menuActivityController(Size viewport) {
  final specs = menuBridgePanelSpecs(
    hasHangar: false,
    hasLocalTools: false,
    profileIds: const [],
    relayPages: const {'officialFleet'},
  );
  final controller = MenuWorkspaceController(scope: Object(), panels: specs)
    ..recover('officialFleet', viewport);
  if (viewport.width >= 900) {
    final rect = controller.boundsFor('officialFleet', viewport);
    final resized = Size(viewport.width, rect.height);
    controller
      ..resizeTo(controller.openPanels.single, resized, viewport)
      ..recover('officialFleet', resized);
  }
  return controller;
}
