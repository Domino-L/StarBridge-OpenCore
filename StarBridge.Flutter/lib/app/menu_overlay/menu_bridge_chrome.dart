import 'package:flutter/material.dart';

import 'menu_overlay_locale.dart';
import 'menu_bridge_dock.dart';
import 'menu_backdrop_text.dart';
import 'tools/menu_tools.dart';
import 'menu_panel_recovery_identity.dart';
import 'menu_bridge_panels.dart';
import 'menu_bridge_style.dart';
import 'menu_hud_menu_hooks.dart';
import 'menu_hud_quick_panel.dart' show MenuHudGraphicsAvailability;
import 'menu_workspace_controller.dart';
import 'menu_local_tools.dart';
import 'menu_bridge_header.dart';
import '../../platform/window/menu_display_preferences.dart';
import '../../platform/window/menu_toolbar_preferences.dart';
import '../localization/app_strings.dart';
import '../../platform/window/menu_desktop_widgets.dart';
import 'menu_exec_hangar_widget.dart';
import 'menu_bridge_preview.dart';
import 'menu_all_tools_panel.dart';
import 'menu_dock_capacity.dart';
import 'tools/menu_tool_descriptor.dart';

Widget buildMenuBridgeChrome(
  BuildContext context,
  BoxConstraints bounds,
  MenuBridgePreview widget, {
  required MenuWorkspaceController workspace,
  required MenuLocalToolsController? localTools,
  required MenuDesktopWidgets desktopWidgets,
  required bool editingWidgets,
  required String? notice,
  required ValueChanged<String> toggle,
  required VoidCallback openSettings,
  required VoidCallback onAddHangar,
  required VoidCallback onEditHangar,
  required VoidCallback onToggleEditing,
  required void Function(MenuDesktopWidgets, bool) changeWidgets,
  bool allToolsOpen = false,
  LayerLink? allToolsLink,
  VoidCallback? onAllTools,
  Key? dockKey,
  ValueChanged<MenuDockLayout>? onDockLayout,
}) {
  final toolbar = localTools?.toolbar ?? const MenuToolbarPreferences();
  final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
  final contextStrip = BridgeContextPreview(
    live: widget.friends != null,
    values: widget.contextValues,
    preferences: localTools?.display ?? const MenuDisplayPreferences(),
  );
  final dock = BridgePreviewDock(
    key: dockKey,
    relayPages: widget.relayPages.keys.toSet(),
    execHangarEnabled: widget.hangar != null,
    attention: widget.attention,
    preferences: toolbar,
    localToolsEnabled: localTools != null,
    featuresEnabled: widget.settingsPreview || widget.onFeatureVisible != null,
    selected: workspace.activeId,
    openPanels: {
      if (widget.features['hud']?.hudEnabled == true) 'hud',
      for (final panel in menuToolsById.keys)
        if (panel != 'hud' && workspace.isOpen(panel)) panel,
    },
    onToggle: toggle,
    recoveryIdentities: menuPanelRecoveryIdentities(workspace.openPanels),
    hudBusy: widget.features['hud']?.busy ?? false,
    onRecover: (panel) => workspace.recover(panel, MediaQuery.sizeOf(context)),
    allToolsOpen: allToolsOpen,
    onAllTools: onAllTools,
    allToolsLink: allToolsLink,
    onLayout: onDockLayout,
  );
  return Padding(
    padding: EdgeInsets.all(!largeText && bounds.maxWidth >= 1100 ? 28 : 16),
    child: Column(
      children: [
        MenuBridgeHeader(
          desktopWidget: desktopWidgets.hangar && widget.hangar != null
              ? MenuExecHangarWidget(
                  port: widget.hangar!,
                  preferences: desktopWidgets,
                  initial: widget.hangarInitial,
                  onSnapshot: widget.onHangarSnapshot,
                  editing: editingWidgets,
                  onOpen: () => toggle('execHangar'),
                  onEdit: onEditHangar,
                  onChanged: changeWidgets,
                )
              : null,
          onAddHangar: widget.hangar == null || desktopWidgets.hangar
              ? null
              : onAddHangar,
          editingWidgets: editingWidgets,
          onEditWidgets: widget.hangar == null ? null : onToggleEditing,
          windowsHidden: workspace.panelsHidden,
          onToggleWindows: workspace.openPanels.isEmpty
              ? null
              : workspace.togglePanelsVisibility,
          onDismiss: widget.onDismiss,
          system24Hour: widget.system24Hour,
          display: localTools?.display ?? const MenuDisplayPreferences(),
          presenceKey:
              widget.contextValues != null && widget.contextValues!.length > 5
              ? widget.contextValues![5]
              : 'presence.unknown',
          onSettings: localTools == null ? null : openSettings,
          onHud: widget.onFeatureVisible == null
              ? (widget.settingsPreview ? () {} : null)
              : () => menuHudToggle(widget),
          hudEnabled: widget.features['hud']?.hudEnabled,
          hudBusy: widget.features['hud']?.busy ?? false,
          hudGraphicsUnsupported:
              widget.features['hud']?.graphicsUnsupported ?? false,
        ),
        if (notice != null) BridgeCaption(notice),
        if (widget.hangarOpenFailed)
          BridgeCaption(
            AppStrings.of(context).text('execHangar.widgetOpenFailed'),
          ),
        if (!widget.settingsPreview &&
            widget.onFeatureVisible != null &&
            (widget.features['hud']?.notice.isNotEmpty ?? false) &&
            !(widget.features['hud']?.graphicsUnsupported ?? false))
          Semantics(
            liveRegion: true,
            child: BridgeCaption(
              widget.features['hud']!.notice,
              key: const ValueKey('menu-hud-notice'),
            ),
          ),
        if (widget.startupMode != 'normal')
          BridgeCaption(
            AppStrings.of(context).text('menu.startup.${widget.startupMode}'),
            key: const Key('menu-startup-status'),
          ),
        if (widget.preferencesFailed)
          BridgeCaption(
            menuText(context, 'menu.overlay.window.settingsTemporary'),
          ),
        if (toolbar.atTop) ...[
          const SizedBox(height: 16),
          MenuBackdropText(child: dock),
        ],
        const SizedBox(height: 22),
        const Spacer(),
        const SizedBox(height: 16),
        if (localTools?.display.hasContext ?? true)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: MenuBackdropText(
                  child: largeText
                      ? SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: contextStrip,
                        )
                      : contextStrip,
                ),
              ),
            ),
          ),
        if (!toolbar.atTop) MenuBackdropText(child: dock),
        const SizedBox(height: 12),
        MenuBackdropText(
          child: BridgeCaption(
            widget.friends == null && !widget.settingsPreview
                ? menuText(context, 'menu.overlay.window.preview')
                : AppStrings.of(context).text('overlay.sections.menu'),
          ),
        ),
      ],
    ),
  );
}

/// The all-tools panel follows the 全部工具 cell: above it when the toolbar
/// is at the bottom (default), below it when the toolbar is at the top.
Widget buildMenuAllToolsOverlay(
  BuildContext context,
  MenuBridgePreview widget, {
  required MenuWorkspaceController workspace,
  required MenuLocalToolsController? localTools,
  required LayerLink link,
  required bool hangarWidgetShown,
  required ValueChanged<String> onOpen,
  required ValueChanged<bool> onHangarWidget,
  MenuDockLayout? dockLayout,
}) {
  final toolbar = localTools?.toolbar ?? const MenuToolbarPreferences();
  final size = MediaQuery.sizeOf(context);
  final width = (size.width - 32).clamp(280.0, 1060.0);
  return Positioned.fill(
    child: Stack(
      children: [
        CompositedTransformFollower(
          link: link,
          showWhenUnlinked: false,
          targetAnchor: toolbar.atTop
              ? Alignment.bottomCenter
              : Alignment.topCenter,
          followerAnchor: toolbar.atTop
              ? Alignment.topCenter
              : Alignment.bottomCenter,
          offset: Offset(0, toolbar.atTop ? 8 : -8),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: width,
              minWidth: width,
              maxHeight: size.height * .62,
            ),
            child: MenuAllToolsPanel(
              preferences: toolbar,
              capabilities: MenuToolCapabilities(
                features:
                    widget.settingsPreview || widget.onFeatureVisible != null,
                localTools: localTools != null,
                hangar: widget.hangar != null,
                relayPages: widget.relayPages.keys.toSet(),
              ),
              attention: widget.attention,
              hudEnabled: widget.features['hud']?.hudEnabled,
              openPanels: {
                for (final panel in menuToolsById.keys)
                  if (workspace.isOpen(panel)) panel,
              },
              onOpen: onOpen,
              onPreferences: localTools == null
                  ? null
                  : (value) => localTools.settings(toolbar: value),
              hangarWidgetAvailable: widget.hangar != null,
              hangarWidgetShown: hangarWidgetShown,
              onHangarWidget: onHangarWidget,
              dockLayout: dockLayout,
            ),
          ),
        ),
      ],
    ),
  );
}
