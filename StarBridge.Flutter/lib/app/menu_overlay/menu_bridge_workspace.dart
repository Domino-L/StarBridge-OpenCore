import 'menu_overlay_locale.dart';

import 'package:flutter/material.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../platform/window/menu_shortcut_settings.dart';
import '../../platform/window/menu_screenshot_directory.dart';
import '../../platform/window/menu_external_browser_preferences.dart';
import '../../features/overlay_settings/menu_browser_resume_controller.dart';
import '../composition/menu_profile_page.dart';
import '../../features/personal_profile/profile_wallpaper_packs.dart';
import 'menu_friends_view.dart';
import 'menu_comms_view.dart';
import 'menu_overlay_workspace.dart';
import 'menu_workspace_controller.dart';
import 'menu_profile_view.dart';
import 'menu_feature_view.dart';
import 'menu_local_tools.dart';
import '../../platform/window/menu_exec_hangar_summary.dart';
import 'menu_browser_citizen.dart';
import 'tools/menu_tools.dart';
import 'tools/menu_tool_descriptor.dart';

class MenuBridgeWorkspace extends StatelessWidget {
  const MenuBridgeWorkspace({
    super.key,
    required this.controller,
    this.friends,
    this.onFriendsAction,
    this.comms,
    this.onCommsAction,
    this.onProfileMessage,
    this.onCommsCompose,
    this.commsDisconnected = false,
    this.onProfile,
    this.profiles = const {},
    this.selfProfileIds = const {},
    this.ownerWallpaperLookup,
    required this.onRefresh,
    this.onProfileCommand,
    this.features = const {},
    this.onFeatureAction,
    this.localTools,
    this.shortcutSettings,
    this.browserResume,
    this.screenshotDirectory,
    this.externalBrowser,
    this.safeMode = false,
    this.hangar,
    this.hangarInitial,
    this.onHangarSnapshot,
    this.hangarPinned = false,
    this.onHangarPinned,
    this.onHangarSettings,
    this.relayPages = const {},
  });
  final MenuWorkspaceController controller;
  final MenuFriendsView? friends;
  final void Function(String action, String key, String value)? onFriendsAction;
  final MenuCommsView? comms;
  final void Function(String, String)? onCommsAction;
  final ValueChanged<String>? onProfileMessage;
  final void Function(String action, String key, String text, int revision)?
  onCommsCompose;
  final bool commsDisconnected;
  final void Function(String source, String key)? onProfile;
  final Map<String, MenuProfileView> profiles;
  final Set<String> selfProfileIds;
  final WallpaperImageLookup? ownerWallpaperLookup;
  final ValueChanged<String> onRefresh;
  final void Function(String window, String mode, String command)?
  onProfileCommand;
  final Map<String, MenuFeatureView> features;
  final void Function(String tool, String key, String value)? onFeatureAction;
  final MenuLocalToolsController? localTools;
  final MenuShortcutSettingsPort? shortcutSettings;
  final MenuBrowserResumeController? browserResume;
  final MenuScreenshotDirectoryPort? screenshotDirectory;

  /// D346 A: built-in browser or default-browser small window; null asks
  /// nothing and keeps the built-in browser.
  final MenuExternalBrowserPreferencesPort? externalBrowser;
  final bool safeMode;
  final MenuExecHangarSummaryPort? hangar;
  final MenuExecHangarSummary? hangarInitial;
  final ValueChanged<MenuExecHangarSummary>? onHangarSnapshot;
  final bool hangarPinned;
  final ValueChanged<bool>? onHangarPinned;
  final VoidCallback? onHangarSettings;

  /// Client pages shown through the page relay, by panel id.
  final Map<String, Widget Function()> relayPages;

  /// D163: a visitor's RSI page in the menu browser; null when the browser is
  /// not available, so the profile window does not offer it.
  MenuOpenRsiCitizen? get openRsiCitizen => menuOpenRsiCitizen(
    pages: localTools?.citizenPages,
    safeMode: safeMode,
    showBrowser: () => controller.open('browser'),
  );
  @override
  Widget build(BuildContext context) {
    final capabilities = MenuToolCapabilities(
      features: onFeatureAction != null,
      localTools: localTools != null,
      hangar: hangar != null,
      relayPages: relayPages.keys.toSet(),
    );
    return MenuOverlayWorkspace(
      controller: controller,
      bridgeStyle: true,
      closeLabel: menuText(context, 'menu.overlay.window.closeWindow'),
      moveLabel: menuText(context, 'menu.overlay.window.move'),
      resizeLabel: menuText(context, 'menu.overlay.window.resize'),
      panels: [
        for (final tool in menuTools)
          if (tool.canOpen(capabilities))
            MenuPanelContent(
              id: tool.id,
              title: menuText(context, tool.windowTitleKey ?? tool.titleKey),
              icon: tool.windowIcon,
              chromeHidden: tool.chromeHidden?.call(this),
              builder: (context, _) => tool.build(context, this),
            ),
        if (localTools != null)
          MenuPanelContent(
            id: 'settings',
            title: menuText(context, 'menu.overlay.window.settings'),
            icon: StarBridgeIconSemantic.friends,
            builder: (_, _) => MenuLocalSettings(
              tools: localTools!,
              workspace: controller,
              shortcutSettings: shortcutSettings,
              browserResume: browserResume,
              screenshotDirectory: screenshotDirectory,
              externalBrowser: externalBrowser,
              capabilities: capabilities,
              hangarWidgetShown: hangar == null ? null : hangarPinned,
              onHangarWidget: hangar == null ? null : onHangarPinned,
            ),
          ),
        for (final entry in profiles.entries)
          MenuPanelContent(
            id: entry.key,
            title: menuText(context, 'menu.overlay.window.profile'),
            icon: StarBridgeIconSemantic.friends,
            builder: (_, _) => MenuProfileWindowPage(
              view: entry.value,
              wallpaperLookup: selfProfileIds.contains(entry.key)
                  ? ownerWallpaperLookup
                  : null,
              onRefresh: () => onRefresh(entry.key),
              window: entry.key,
              onOpenRsi: openRsiCitizen,
              onFriendCommand: onProfileCommand == null
                  ? null
                  : (mode, command) =>
                        onProfileCommand!(entry.key, mode, command),
              onMessage: onProfileMessage == null
                  ? null
                  : () => onProfileMessage!(entry.key),
            ),
          ),
      ],
    );
  }
}
