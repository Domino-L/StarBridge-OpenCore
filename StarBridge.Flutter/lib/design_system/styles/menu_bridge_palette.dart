import 'package:flutter/material.dart';

import '../tokens/starbridge_tokens.dart';
import 'menu_bridge_theme.dart';

abstract final class BridgeInk {
  // Constant-only menu chrome mirrors the client dark tokens. Regression
  // tests compare these aliases against FutureRestraintStyle.
  static const text = Color(0xffe7eef2);
  static const muted = Color(0xff93a4ae);
  static const blue = Color(0xff4cb2f5);
  static const line = Color(0xff4c616e);
  static const green = Color(0xff3ed59a);
  static const amber = Color(0xfff5b544);
  static const danger = Color(0xfff26d75);
  static const ground = Color(0xff080c10);
  // Match client panel RGB; opacity is specific to the menu desktop.
  static const panel = Color(0xee111920);
  // Windows are reading surfaces, distinct from the translucent desktop chrome.
  static const window = Color(0xfa111920);
  static const divider = Color(0xff26333c);
  static const selected = Color(0xff173348);
  static const scrim = Color(0x85000000);
  static const onAccent = Color(0xff06121b);
  // D387: the all-tools tiles' faint plate (D378 preview: white 3.5%).
  static const tile = Color(0x09ffffff);
  // Game placement chrome retains its original colors and opacity.
  static const placementHover = Color(0xffa0d7fa);
  static const placementLabel = Color(0xf2173348);
  static const placementReadout = Color(0xeb080c10);
  static const placementBarShadow = Color(0x8c000000);
  static const placementToolShadow = Color(0x80000000);
  // D1052 通透 (D1040 → D1046): grouping by tone, never a line on one
  // edge. Windows let the game show through; the menu's own text beneath a
  // window is backed by the window (menu_backdrop_text.dart).
  static const raised = Color(0x08ffffff);
  static const hover = Color(0x14ffffff);
  static const edge = Color(0x00000000);
  static const surface = Color(0xc2111920);
  static const dockFill = Color(0xa3111920);
  static const titleFill = Color(0x00000000);
  static const fieldFill = Color(0x38000000);
  static const selectedFill = Color(0x2e4cb2f5);
  static const edgeActive = Color(0x1fffffff);
  // What lies beneath a window (menu text, lower windows, lit HUD modules)
  // is backed to about this opacity.
  static const backdropOpacity = .985;
}

/// D1040 甲: the menu's corner radii. Windows and floating plates are
/// rounder than the controls inside them.
abstract final class BridgeRadius {
  static const window = 8.0;
  static const plate = 6.0;
  static const control = 4.0;
}

/// Reused menu controls inherit a light desktop theme, while the actual game
/// menu keeps its explicitly dark theme and original translucent palette.
class MenuBridgeColors {
  MenuBridgeColors.of(BuildContext context)
    : tokens = Theme.of(context).extension<StarBridgeTokens>(),
      theme = MenuBridgeTheme.of(context),
      inMenu = Theme.of(context).extension<MenuBridgeTheme>() != null,
      highContrast = MediaQuery.highContrastOf(context);
  final StarBridgeTokens? tokens;

  /// D1056 甲: the in-game menu's one theme; the light desktop preview
  /// keeps following the client tokens.
  final MenuBridgeTheme theme;

  /// Inside the in-game menu (it installs [MenuBridgeTheme]). The
  /// see-through grounds stay there; standalone windows that reuse menu
  /// controls keep their opaque grounds.
  final bool inMenu;
  final bool highContrast;
  bool get light => tokens?.isDark == false;
  Color get text => light ? tokens!.colors.textPrimary : theme.text;
  Color get muted => light ? tokens!.colors.textSecondary : theme.muted;
  Color get blue => highContrast
      ? text
      : light
      ? tokens!.colors.accent
      : theme.blue;
  Color get green => light ? tokens!.colors.success : theme.green;
  Color get amber => light ? tokens!.colors.warning : theme.amber;
  Color get onAccent => light ? tokens!.colors.onAccent : theme.onAccent;
  Color get danger => light ? tokens!.colors.danger : theme.danger;
  Color get line => highContrast
      ? text
      : light
      ? tokens!.surfaces.windowFrame
      : BridgeInk.line;
  Color get ground => light ? tokens!.surfaces.ground.fill : BridgeInk.ground;
  Color get panel => light ? tokens!.surfaces.panel.fill : BridgeInk.panel;
  Color get window => light ? tokens!.surfaces.panel.fill : BridgeInk.window;
  Color get tile => light ? tokens!.surfaces.ground.fill : BridgeInk.tile;
  Color get selected =>
      light ? tokens!.surfaces.selected.fill : BridgeInk.selected;
  // D1040 甲: tone steps; on the light desktop theme they darken instead.
  Color get hover => light ? text.withValues(alpha: .06) : theme.hover;
  Color get raised => light ? text.withValues(alpha: .035) : theme.raised;
  Color get edge => light ? tokens!.surfaces.panel.border : theme.edge;
  Color get surface => light || !inMenu ? window : theme.surface;
  Color get field => light || !inMenu ? ground : theme.fieldFill;
  Color get selectedFill =>
      light ? selected.withValues(alpha: .75) : theme.selectedFill;
  Color get divider => light ? tokens!.surfaces.panel.border : theme.divider;
  Color get dockFill => light || !inMenu ? window : theme.dockFill;
  Color get titleFill => light || !inMenu ? window : theme.titleFill;
  Color get edgeActive => light ? line : theme.edgeActive;
}

/// The one dropdown / context-menu surface for the in-game menu and the
/// friends window (反馈 10: "管理" opened on a different colour than the
/// friend row menu, and the dock menus used the client's raised colour).
/// [MenuNativePopup] applies it by default; callers pass only size limits.
MenuStyle bridgeMenuSurfaceStyle(BuildContext context, {Size? maximumSize}) {
  final ink = MenuBridgeColors.of(context);
  return MenuStyle(
    backgroundColor: WidgetStatePropertyAll(ink.ground),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    side: WidgetStatePropertyAll(BorderSide(color: ink.line)),
    elevation: const WidgetStatePropertyAll(0),
    maximumSize: maximumSize == null
        ? null
        : WidgetStatePropertyAll(maximumSize),
  );
}
