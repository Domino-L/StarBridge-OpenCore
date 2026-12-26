import '../../design_system/styles/menu_bridge_theme.dart';
import 'menu_backdrop_text.dart';
import 'menu_bridge_chrome.dart';
import 'menu_dock_capacity.dart';
import 'menu_overlay_locale.dart';

import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'menu_bridge_panel_specs.dart';
import 'menu_bridge_style.dart';
import 'menu_friends_view.dart';
import 'menu_comms_view.dart';
import 'menu_bridge_workspace.dart';
import '../../features/personal_profile/profile_wallpaper_packs.dart';
import 'menu_hud_menu_hooks.dart';
import 'menu_notice_banner.dart';
import '../../platform/window/menu_notice.dart';
import '../../platform/window/menu_external_browser_preferences.dart';
import 'menu_workspace_controller.dart';
import 'menu_profile_chat_open.dart';
import 'menu_layout_sync.dart';
import 'menu_profile_view.dart';
import 'menu_feature_view.dart';
import 'menu_local_tools.dart';
import '../../platform/window/menu_display_preferences.dart';
import '../../platform/window/menu_social_preferences.dart';
import '../../platform/window/menu_browser_preferences.dart';
import '../../platform/window/menu_browser_favorites.dart';
import '../../platform/window/menu_image_preferences.dart';
import '../../platform/window/menu_screenshot_preferences.dart';
import '../../platform/window/menu_browser_resume.dart';
import '../../platform/window/menu_screenshot_directory.dart';
import '../../features/overlay_settings/menu_browser_resume_controller.dart';
import 'menu_overlay_theme.dart';
import 'menu_chrome_scale.dart';
import '../../platform/window/menu_restore_preferences.dart';
import '../../platform/window/menu_shortcut_settings.dart';
import '../../platform/window/menu_toolbar_preferences.dart';
import '../../platform/window/menu_attention.dart';
import '../../platform/window/menu_desktop_widgets.dart';
import '../../platform/window/menu_exec_hangar_summary.dart';
import 'tools/menu_tool_retired_defaults.dart';

/// Shared workspace presentation. Preview callers cannot acquire authority;
/// live ports are supplied only by the primary owner's current opening lease.
class MenuBridgePreview extends StatefulWidget {
  const MenuBridgePreview({
    super.key,
    required this.visible,
    required this.onDismiss,
    this.friends,
    this.onFriendsVisible,
    this.onFriendsAction,
    this.comms,
    this.onCommsVisible,
    this.onCommsVisibilityChanged,
    this.onCommsAction,
    this.onProfileMessage,
    this.onCommsCompose,
    this.commsDisconnected = false,
    this.onProfileAction,
    this.profiles = const {},
    this.ownerWallpaperLookup,
    this.initialLayout,
    this.onLayoutChanged,
    this.features = const {},
    this.onFeatureVisible,
    this.onFeatureAction,
    this.localCall,
    this.localToolsController,
    this.initialSettings,
    this.scmWebsiteRoot,
    this.onSettingsChanged,
    this.contextValues,
    this.preferencesFailed = false,
    this.shortcutSettings,
    this.browserResume,
    this.screenshotDirectory,
    this.externalBrowser,
    this.system24Hour,
    this.attention = const MenuAttention(),
    this.notice,
    this.onNoticeHold,
    this.recoveryOverlay,
    this.startupMode = 'normal',
    this.settingsPreview = false,
    this.hangar,
    this.hangarInitial,
    this.onHangarSnapshot,
    this.onOpenHangar,
    this.hangarOpenFailed = false,
    this.relayPages = const {},
    this.onRelayPageOpen,
  });
  final bool visible;
  final VoidCallback onDismiss;
  final ValueChanged<int>? onNoticeHold;
  final MenuFriendsView? friends;
  final ValueChanged<bool>? onFriendsVisible;
  final void Function(String action, String key, String value)? onFriendsAction;
  final MenuCommsView? comms;
  final ValueChanged<bool>? onCommsVisible;
  final void Function(bool, int?)? onCommsVisibilityChanged;
  final void Function(String, String)? onCommsAction;
  final MenuProfileChatRequest? onProfileMessage;
  final void Function(String action, String key, String text, int revision)?
  onCommsCompose;
  final bool commsDisconnected;
  final void Function(String action, String window, String source, String key)?
  onProfileAction;
  final Map<String, MenuProfileView> profiles;
  final WallpaperImageLookup? ownerWallpaperLookup;
  final Object? initialLayout;
  final ValueChanged<Map<String, Object?>>? onLayoutChanged;
  final Map<String, MenuFeatureView> features;
  final void Function(String tool, bool visible)? onFeatureVisible;
  final void Function(String tool, String key, String value)? onFeatureAction;
  final MenuLocalCall? localCall;
  final MenuLocalToolsController? localToolsController;
  final Map<String, Object?>? initialSettings;

  /// D402: the region's SCM website root; SCM favourites open there.
  final String? scmWebsiteRoot;
  final ValueChanged<Map<String, Object?>>? onSettingsChanged;
  final List<String>? contextValues;
  final bool preferencesFailed;
  final MenuShortcutSettingsPort? shortcutSettings;
  final MenuBrowserResumePort? browserResume;
  final MenuScreenshotDirectoryPort? screenshotDirectory;
  final MenuExternalBrowserPreferencesPort? externalBrowser;
  final bool? system24Hour;
  final MenuAttention attention;
  final MenuNotice? notice;
  final Widget? recoveryOverlay;
  final String startupMode;

  /// Presentation only; does not supply any live ports or action authority.
  final bool settingsPreview;
  final MenuExecHangarSummaryPort? hangar;
  final MenuExecHangarSummary? hangarInitial;
  final ValueChanged<MenuExecHangarSummary>? onHangarSnapshot;
  final VoidCallback? onOpenHangar;
  final bool hangarOpenFailed;

  /// Client pages shown through the page relay, by panel id; empty without it.
  final Map<String, Widget Function()> relayPages;
  final void Function(String panel, bool Function() current)? onRelayPageOpen;
  @override
  State<MenuBridgePreview> createState() => _MenuBridgePreviewState();
}

class _MenuBridgePreviewState extends State<MenuBridgePreview> {
  late final MenuWorkspaceController workspace;
  final _profileChat = MenuProfileChatOpen();
  bool _friendsShown = false, _commsShown = false;
  final _featuresShown = <String>{};
  String _lastChromeState = '';
  final _scope = Object();
  final _profileTargets = <String, ({String source, String key})>{};
  int _profileSerial = 0, _fleetNavigation = 0;
  bool _updatingProfiles = false;
  String? _notice;
  MenuLocalToolsController? localTools;
  MenuBrowserResumeController? _browserResume;
  MenuDesktopWidgets _desktopWidgets = const MenuDesktopWidgets();
  bool _editingWidgets = false;

  /// D378: the all-tools panel; opening any tool folds it away.
  bool _allTools = false;
  final _allToolsLink = LayerLink();

  /// D378 review P1: a top toolbar sits below the header column (clock,
  /// widget bar, notices), so its real bottom edge — measured after layout,
  /// with the interface scale — is where the windows may start.
  final _dockKey = GlobalKey();
  final _backdropText = MenuBackdropTextRegistry();

  /// Written by the toolbar while it builds; read by the all-tools panel.
  MenuDockLayout? _dockLayout;
  double _topInset = 0;
  void _measureDock(Duration _) {
    if (!mounted || !widget.visible) return;
    final atTop = localTools?.toolbar.atTop ?? false;
    final dock = _dockKey.currentContext?.findRenderObject();
    final stack = context.findRenderObject();
    var inset = 0.0;
    if (atTop && dock is RenderBox && stack is RenderBox && dock.attached) {
      inset =
          dock.localToGlobal(Offset(0, dock.size.height), ancestor: stack).dy +
          8;
    }
    if ((inset - _topInset).abs() > 1) setState(() => _topInset = inset);
  }

  List<MenuPanelSpec> get _specs => menuBridgePanelSpecs(
    hasHangar: widget.hangar != null,
    relayPages: widget.relayPages.keys.toSet(),
    hasLocalTools: widget.localCall != null,
    profileIds: _profileTargets.keys,
    hasFeatures: widget.onFeatureVisible != null,
    hasComms: widget.comms != null,
  );

  void _openProfile(String source, String key) {
    for (final entry in _profileTargets.entries) {
      if (entry.value == (source: source, key: key)) {
        workspace.open(entry.key);
        return;
      }
    }
    if (_profileTargets.length >= 4) {
      setState(
        () => _notice = menuText(context, 'menu.overlay.window.profileLimit'),
      );
      return;
    }
    final id = 'p${++_profileSerial}';
    _profileTargets[id] = (source: source, key: key);
    _updatingProfiles = true;
    workspace.reconcile(scope: _scope, panels: _specs);
    workspace.open(id);
    _updatingProfiles = false;
    _workspaceChanged();
    widget.onProfileAction?.call('open', id, source, key);
  }

  @override
  void initState() {
    super.initState();
    _desktopWidgets =
        MenuDesktopWidgets.parse(widget.initialSettings?['widgets']) ??
        const MenuDesktopWidgets();
    if (widget.localToolsController != null || widget.localCall != null) {
      localTools =
          widget.localToolsController ??
          MenuLocalToolsController(
            widget.localCall!,
            locale: () => Localizations.localeOf(context),
          );
      localTools!.addListener(_localChanged);
      localTools!.scmWebsiteRoot = widget.scmWebsiteRoot;
      final settings = widget.initialSettings;
      if (settings != null) {
        localTools!.display =
            MenuDisplayPreferences.fromSettings(settings) ??
            const MenuDisplayPreferences();
        localTools!.dimming = (settings['dimming'] as num).toDouble();
        localTools!.social = MenuSocialPreferences.fromSettings(settings)!;
        localTools!.restore = MenuRestorePreferences.fromSettings(settings)!;
        localTools!.browser = MenuBrowserPreferences.fromSettings(settings)!;
        localTools!.browserFavorites = MenuBrowserFavorites.fromSettings(
          settings,
        );
        localTools!.imagePreferences = MenuImagePreferences.fromSettings(
          settings,
        )!;
        localTools!.screenshotPreferences =
            MenuScreenshotPreferences.fromSettings(settings)!;
        localTools!.snapWindows = settings['snapWindows'] == true;
        localTools!.toolbar =
            MenuToolbarPreferences.parse(settings['toolbar']) ??
            const MenuToolbarPreferences();
      }
    }
    workspace = MenuWorkspaceController(
      scope: _scope,
      panels: _specs,
      retiredDefaults: menuToolRetiredDefaults,
    );
    workspace.snapWindows = localTools?.snapWindows ?? false;
    workspace.restoreLastFocus = localTools?.restore.lastFocus ?? true;
    if (widget.initialLayout != null) {
      workspace.restoreLayout(
        menuRestorableWorkspaceLayout(widget.initialLayout),
        lease: workspace.captureLayoutLease(),
        reopenPanels:
            widget.startupMode == 'normal' &&
            (localTools?.restore.remembersWindows ?? false),
      );
    }
    workspace.setVisible(widget.visible);
    workspace.addListener(_workspaceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _workspaceChanged();
    });
  }

  void _workspaceChanged() {
    if (!workspace.panelsVisible || workspace.activeId != 'officialFleet') {
      _fleetNavigation++;
    }
    if (_updatingProfiles) return;
    for (final id in _profileTargets.keys.toList()) {
      if (!workspace.isOpen(id)) {
        final target = _profileTargets.remove(id)!;
        widget.onProfileAction?.call('close', id, target.source, target.key);
        _notice = null;
      }
    }
    final friends = workspace.panelsVisible && workspace.isOpen('friends');
    for (final id in const ['organizations', 'rooms', 'hud']) {
      final shown = id == 'hud'
          ? widget.visible
          : workspace.panelsVisible &&
                workspace.isOpen(id) &&
                // The client page reads for itself; the old feed stays off.
                !(id == 'organizations' &&
                    widget.relayPages.containsKey('organizations'));
      if (shown != _featuresShown.contains(id)) {
        shown ? _featuresShown.add(id) : _featuresShown.remove(id);
        widget.onFeatureVisible?.call(id, shown);
      }
    }
    final comms = workspace.panelsVisible && workspace.isOpen('comms');
    if (friends != _friendsShown) {
      _friendsShown = friends;
      widget.onFriendsVisible?.call(friends);
    }
    if (comms != _commsShown) {
      _commsShown = comms;
      final notify = widget.onCommsVisibilityChanged;
      if (notify != null) {
        notify(comms, _profileChat.openingRequest);
      } else {
        widget.onCommsVisible?.call(comms);
      }
    }
    // Only registered tool kinds leave the desktop, never business targets.
    final layout = workspace.exportLayout();
    widget.onLayoutChanged?.call(
      menuPersistentWorkspaceLayout(
        layout,
        rememberWindows: localTools?.restore.remembersWindows == true,
      ),
    );
    final chromeState =
        '${workspace.visible}:${workspace.panelsHidden}:${workspace.activeId}:${workspace.openPanels.map((p) => p.id).join(',')}';
    if (_lastChromeState != chromeState) {
      _lastChromeState = chromeState;
      setState(() {});
    }
  }

  @override
  void dispose() {
    _browserResume?.dispose();
    localTools?.removeListener(_localChanged);
    if (widget.localToolsController == null) localTools?.dispose();
    workspace.removeListener(_workspaceChanged);
    workspace.dispose();
    _backdropText.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(MenuBridgePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible && _allTools) _allTools = false;
    localTools?.scmWebsiteRoot = widget.scmWebsiteRoot;
    if (widget.settingsPreview &&
        oldWidget.initialSettings != widget.initialSettings) {
      _desktopWidgets =
          MenuDesktopWidgets.parse(widget.initialSettings?['widgets']) ??
          const MenuDesktopWidgets();
    }
    if (!setEquals(
      oldWidget.relayPages.keys.toSet(),
      widget.relayPages.keys.toSet(),
    )) {
      workspace.reconcile(scope: _scope, panels: _specs);
    }
    if (oldWidget.browserResume != widget.browserResume) {
      _browserResume?.dispose();
      _browserResume = null;
    }
    if (widget.visible != oldWidget.visible) {
      workspace.setVisible(
        widget.visible,
        retainPanels: localTools?.restoreDesktop ?? false,
      );
    }
  }

  void toggle(String panel) {
    if (panel == 'hud' && widget.settingsPreview) return;
    if (_allTools) setState(() => _allTools = false);
    final wasOpen = workspace.isOpen(panel);
    workspace.open(panel);
    if (panel == 'officialFleet') {
      final navigation = ++_fleetNavigation;
      widget.onRelayPageOpen?.call(
        panel,
        () =>
            mounted &&
            widget.visible &&
            workspace.panelsVisible &&
            workspace.activeId == panel &&
            _fleetNavigation == navigation,
      );
    }
    final size = MediaQuery.sizeOf(context);
    final rect = workspace.boundsFor(panel, size);
    if (!(Offset.zero & size).overlaps(
      Rect.fromLTWH(rect.left, rect.top, rect.width, 36),
    )) {
      workspace.recover(panel, size);
    }
    if (panel == 'screenshot' && !wasOpen && localTools?.screenshot == null) {
      unawaited(localTools?.image(capture: true));
    }
  }

  void _localChanged() {
    if (localTools case final tools?) {
      workspace.snapWindows = tools.snapWindows;
      workspace.restoreLastFocus = tools.restore.lastFocus;
      widget.onSettingsChanged?.call({
        ...tools.display.toSettingsPatch(),
        ...tools.social.toSettingsPatch(),
        'dimming': tools.dimming,
        ...tools.restore.toSettingsPatch(),
        'snapWindows': tools.snapWindows,
        'toolbar': tools.toolbar.toMap(),
        ...tools.browser.toSettingsPatch(),
        ...tools.browserFavorites.toSettingsPatch(),
        ...tools.imagePreferences.toSettingsPatch(),
        ...tools.screenshotPreferences.toSettingsPatch(),
        'widgets': _desktopWidgets.toMap(),
      });
      _workspaceChanged();
    }
    if (mounted) setState(() {});
  }

  void _changeWidgets(MenuDesktopWidgets value, bool persist) {
    setState(() => _desktopWidgets = value);
    if (persist) _localChanged();
  }

  void _pinHangar(bool value) {
    _changeWidgets(_desktopWidgets.copyWith(hangar: value), true);
    if (value) workspace.close('execHangar');
  }

  /// D1056 甲: the in-game menu installs its theme, so its see-through
  /// grounds stay inside the menu.
  @override
  Widget build(BuildContext context) =>
      MenuBridgeThemeScope(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_measureDock);
    if (!widget.visible) return const SizedBox.expand();
    if (menuHudPlacementFor(widget) case final placing?) {
      return MenuPresentation(
        safeMode: widget.startupMode == 'safe',
        reduceMotion: localTools?.display.reduceMotion ?? false,
        child: placing,
      );
    }
    return MenuPresentation(
      highContrast: localTools?.display.highContrast ?? false,
      tooltipDelayMilliseconds:
          localTools?.display.tooltipDelayMilliseconds ?? 500,
      reduceMotion: localTools?.display.reduceMotion ?? false,
      textScalePercent: localTools?.display.textScalePercent ?? 100,
      safeMode: widget.startupMode == 'safe',
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): widget.onDismiss,
        },
        child: Focus(
          autofocus: true,
          child: Material(
            type: MaterialType.transparency,
            child: DefaultTextStyle(
              style: const TextStyle(
                fontFamily: 'Source Sans 3',
                fontFamilyFallback: ['Source Han Sans CN'],
                color: BridgeInk.text,
                fontSize: 15,
                height: 1.4,
              ),
              child: MenuBackdropTextScope(
                registry: _backdropText,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ExcludeSemantics(
                      excluding: widget.recoveryOverlay != null,
                      child: IgnorePointer(
                        ignoring: widget.recoveryOverlay != null,
                        child: ExcludeFocus(
                          excluding: widget.recoveryOverlay != null,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              MenuHudScrim(
                                scrimKey: const ValueKey('menu-game-scrim'),
                                quick: workspace.isOpen('hud')
                                    ? widget.features['hud']?.hudQuick
                                    : null,
                                color: localTools == null
                                    ? BridgeInk.scrim
                                    : BridgeInk.scrim.withValues(
                                        alpha: localTools!.dimming,
                                      ),
                              ),
                              RepaintBoundary(
                                key: const ValueKey(
                                  'menu-chrome-paint-boundary',
                                ),
                                child: MenuChromeScale(
                                  percent:
                                      localTools
                                          ?.display
                                          .interfaceScalePercent ??
                                      0,
                                  child: SafeArea(
                                    child: LayoutBuilder(
                                      builder: (context, bounds) =>
                                          buildMenuBridgeChrome(
                                            context,
                                            bounds,
                                            widget,
                                            workspace: workspace,
                                            localTools: localTools,
                                            desktopWidgets: _desktopWidgets,
                                            editingWidgets: _editingWidgets,
                                            notice: _notice,
                                            toggle: toggle,
                                            openSettings: () =>
                                                toggle('settings'),
                                            onAddHangar: () => _pinHangar(true),
                                            onEditHangar: () => setState(
                                              () => _editingWidgets = true,
                                            ),
                                            onToggleEditing: () => setState(
                                              () => _editingWidgets =
                                                  !_editingWidgets,
                                            ),
                                            changeWidgets: _changeWidgets,
                                            allToolsOpen: _allTools,
                                            allToolsLink: _allToolsLink,
                                            dockKey: _dockKey,
                                            onDockLayout: (layout) =>
                                                _dockLayout = layout,
                                            onAllTools: () => setState(
                                              () => _allTools = !_allTools,
                                            ),
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                              Padding(
                                // D378: a top toolbar keeps its band clear; the
                                // default bottom toolbar uses the size tiers'
                                // own bottom reserve.
                                padding: EdgeInsets.only(
                                  top: (localTools?.toolbar.atTop ?? false)
                                      ? _topInset
                                      : 0,
                                ),
                                child: MenuBridgeWorkspace(
                                  relayPages: widget.relayPages,
                                  hangar: widget.hangar,
                                  hangarInitial: widget.hangarInitial,
                                  onHangarSnapshot: widget.onHangarSnapshot,
                                  hangarPinned: _desktopWidgets.hangar,
                                  onHangarPinned: _pinHangar,
                                  onHangarSettings: widget.onOpenHangar,
                                  safeMode: widget.startupMode == 'safe',
                                  controller: workspace,
                                  shortcutSettings: widget.shortcutSettings,
                                  screenshotDirectory:
                                      widget.screenshotDirectory,
                                  externalBrowser: widget.externalBrowser,
                                  browserResume: widget.browserResume == null
                                      ? null
                                      : (_browserResume ??=
                                            MenuBrowserResumeController(
                                              widget.browserResume!,
                                            )),
                                  localTools: localTools,
                                  features: widget.features,
                                  onFeatureAction: widget.onFeatureAction,
                                  friends: widget.friends,
                                  onFriendsAction: widget.onFriendsAction,
                                  comms: widget.comms,
                                  onCommsAction: widget.onCommsAction,
                                  onProfileMessage:
                                      widget.onProfileMessage == null
                                      ? null
                                      : (key) => unawaited(
                                          _profileChat.open(
                                            workspace,
                                            key,
                                            widget.onProfileMessage!,
                                          ),
                                        ),
                                  onCommsCompose: widget.onCommsCompose,
                                  commsDisconnected: widget.commsDisconnected,
                                  onProfile: widget.onProfileAction == null
                                      ? null
                                      : _openProfile,
                                  ownerWallpaperLookup:
                                      widget.ownerWallpaperLookup,
                                  selfProfileIds: {
                                    for (final entry in _profileTargets.entries)
                                      if (entry.value.source == 'self')
                                        entry.key,
                                  },
                                  profiles: {
                                    for (final id in _profileTargets.keys)
                                      id:
                                          widget.profiles[id] ??
                                          const MenuProfileView('loading'),
                                  },
                                  onRefresh: (id) => widget.onProfileAction
                                      ?.call('refresh', id, '', ''),
                                  onProfileCommand:
                                      widget.onProfileAction == null
                                      ? null
                                      : (id, mode, command) =>
                                            widget.onProfileAction!(
                                              'friend',
                                              id,
                                              mode,
                                              command,
                                            ),
                                ),
                              ),
                              if (_allTools)
                                buildMenuAllToolsOverlay(
                                  context,
                                  widget,
                                  workspace: workspace,
                                  localTools: localTools,
                                  link: _allToolsLink,
                                  hangarWidgetShown: _desktopWidgets.hangar,
                                  onOpen: toggle,
                                  onHangarWidget: _pinHangar,
                                  dockLayout: _dockLayout,
                                ),
                              if (widget.notice case final notice?)
                                PositionedDirectional(
                                  top: 64,
                                  end: 16,
                                  width: (MediaQuery.sizeOf(context).width - 32)
                                      .clamp(0, 360),
                                  child: MenuNoticeBanner(
                                    notice: notice,
                                    onHold: widget.onNoticeHold,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (widget.recoveryOverlay != null) widget.recoveryOverlay!,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
